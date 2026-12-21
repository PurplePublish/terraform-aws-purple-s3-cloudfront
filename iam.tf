resource "aws_iam_user" "default" {
  count = var.create_iam_user ? 1 : 0

  name = coalesce(var.bucket_iam_user_name, var.bucket_name)
}

resource "aws_iam_access_key" "default" {
  count = var.create_iam_user ? 1 : 0

  user = aws_iam_user.default[0].name
}

# The user and its key were created without count before create_iam_user existed
moved {
  from = aws_iam_user.default
  to   = aws_iam_user.default[0]
}

moved {
  from = aws_iam_access_key.default
  to   = aws_iam_access_key.default[0]
}

moved {
  from = aws_iam_user_policy_attachment.bucket
  to   = aws_iam_user_policy_attachment.bucket[0]
}

resource "aws_iam_policy" "bucket" {
  name = "s3-${var.bucket_name}"

  lifecycle {
    precondition {
      condition = (
        (length(var.trusted_external_ids) > 0 || (var.bucket_role_name == null && var.bucket_read_role_name == null)) &&
        (var.bucket_read_role_name == null || length(local.read_principal_arns) > 0) &&
        # A second bucket of the same team would otherwise reuse the first bucket's read role name
        (var.bucket_role_name == null || var.bucket_read_role_name != null || length(local.read_principal_arns) == 0) &&
        # Without the user and without a role Purple would lose all access to the bucket, unless the consuming
        # stack attaches the bucket policy to roles of its own
        (var.create_iam_user || length(var.trusted_external_ids) > 0 || var.access_policy_attached_elsewhere)
      )
      error_message = "create_iam_user = false (without access_policy_attached_elsewhere), bucket_role_name and bucket_read_role_name need trusted_external_ids, bucket_read_role_name needs read principals, and bucket_role_name needs bucket_read_role_name while the read role exists."
    }
  }

  policy = <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {
        "Effect": "Allow",
        "Action": [
            "polly:StartSpeechSynthesisTask",
            "polly:GetSpeechSynthesisTask"
        ],
        "Resource": [
            "*"
        ]
    },
    {
        "Effect": "Allow",
        "Action": [
            "s3:ListBucket"
        ],
        "Resource": [
            "${module.bucket.s3_bucket_arn}"
        ]
    },
    {
      "Effect": "Allow",
      "Action": [
        "s3:PutObject",
        "s3:PutObjectAcl",
        "s3:GetObjectAcl",
        "s3:DeleteObject",
        "s3:GetObject",
        "s3:AbortMultipartUpload"
      ],
      "Resource": "${module.bucket.s3_bucket_arn}/*"
    }
  ]
}
EOF

}

resource "aws_iam_user_policy_attachment" "bucket" {
  count = var.create_iam_user ? 1 : 0

  user       = aws_iam_user.default[0].name
  policy_arn = aws_iam_policy.bucket.arn
}

// ==========================================================================================================================
// Assumable roles
// ==========================================================================================================================

locals {
  # Nobody could assume a role without a team id to pass as ExternalId, so the roles wait for one
  create_roles = length(var.trusted_external_ids) > 0

  # The first team id names the roles; further teams sharing the bucket are appended to the list
  role_name_suffix = local.create_roles ? var.trusted_external_ids[0] : ""
  access_role_name = coalesce(var.bucket_role_name, "purple-access-${local.role_name_suffix}")
  read_role_name   = coalesce(var.bucket_read_role_name, "purple-read-${local.role_name_suffix}")

  trusted_account_roots = [for id in var.trusted_account_ids : "arn:aws:iam::${id}:root"]
  trusted_service_roles = [for id in var.trusted_account_ids : "arn:aws:iam::${id}:role${var.trusted_service_role_path}*"]

  # null means the SSO role of the permission set in every trusted account, [] switches it off. The SSO role's
  # path holds the Identity Center region, except for instances in us-east-1, so the pattern covers both. The role
  # name ends in a 16-character suffix; matching it with ? keeps out permission sets whose names merely start alike.
  debug_principal_arns = var.trusted_debug_principal_arns != null ? var.trusted_debug_principal_arns : [
    for id in var.trusted_account_ids : "arn:aws:iam::${id}:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_PurpleBucketDebug_????????????????"
  ]
  read_principal_arns = var.trusted_read_principal_arns != null ? var.trusted_read_principal_arns : [
    for id in var.trusted_account_ids : "arn:aws:iam::${id}:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_PurpleBucketRead_????????????????"
  ]
}

resource "aws_iam_role" "access" {
  count = local.create_roles ? 1 : 0

  name = local.access_role_name

  lifecycle {
    # Only principals of the trusted accounts can match, since those accounts are the trust policy's principals
    precondition {
      condition = alltrue([
        for arn in concat(local.debug_principal_arns, local.read_principal_arns) : contains(var.trusted_account_ids, split(":", arn)[4])
      ])
      error_message = "trusted_debug_principal_arns and trusted_read_principal_arns must name principals in trusted_account_ids."
    }
  }

  # The accounts are the principal, so the ExternalId and the caller's ARN decide who gets in
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Action    = "sts:AssumeRole"
        Principal = { AWS = local.trusted_account_roots }
        Condition = {
          StringEquals = { "sts:ExternalId" = var.trusted_external_ids }
          ArnLike      = { "aws:PrincipalArn" = concat(local.trusted_service_roles, local.debug_principal_arns) }
        }
      },
      {
        # EKS Pod Identity passes transitive session tags, which a chained AssumeRole may only carry with TagSession.
        # Its own statement, so tagging never depends on the ExternalId being part of that check; it grants no access.
        Effect    = "Allow"
        Action    = "sts:TagSession"
        Principal = { AWS = local.trusted_account_roots }
        Condition = {
          ArnLike = { "aws:PrincipalArn" = concat(local.trusted_service_roles, local.debug_principal_arns) }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "access" {
  count = local.create_roles ? 1 : 0

  role       = aws_iam_role.access[0].name
  policy_arn = aws_iam_policy.bucket.arn
}

resource "aws_iam_role" "read" {
  count = local.create_roles && length(local.read_principal_arns) > 0 ? 1 : 0

  name = local.read_role_name

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Action    = "sts:AssumeRole"
        Principal = { AWS = local.trusted_account_roots }
        # No ExternalId: only people assume this role, and the console's switch role cannot pass one. A team id
        # guards against a confused deputy, which a service acting for several teams is and a person is not.
        Condition = {
          ArnLike = { "aws:PrincipalArn" = local.read_principal_arns }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "read" {
  count = length(aws_iam_role.read)

  name = "s3-read"
  role = aws_iam_role.read[0].name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket", "s3:ListBucketVersions"]
        Resource = module.bucket.s3_bucket_arn
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:GetObjectVersion"]
        Resource = "${module.bucket.s3_bucket_arn}/*"
      }
    ]
  })
}


# Purple services reach the bucket through an assumable role instead of a long-lived access key.
# The role trusts the Purple accounts, but only their service roles under one IAM path and the
# SSO role of a debug permission set, and only with one of the team ids as ExternalId. A second,
# read-only role serves read access for support. Both roles are only created once the team ids are
# known, and the IAM user with its access key stays until create_iam_user is switched off.

mock_provider "aws" {
  # The IAM resources validate their policy JSON, which a mocked string is not
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{}"
    }
  }

  # Applying attaches the policy by ARN, which the provider validates
  mock_resource "aws_iam_policy" {
    defaults = {
      arn = "arn:aws:iam::123456789012:policy/s3-purple-content-test"
    }
  }
}

# The Lambda@Edge function is not part of what is asserted here
override_module {
  target = module.lambdas
  outputs = {
    tachyon_qualified_arn = "arn:aws:lambda:us-east-1:123456789012:function:tachyon:1"
  }
}

variables {
  bucket_name = "purple-content-test"
}

run "no_role_without_team_ids" {
  command = plan

  assert {
    condition     = length(aws_iam_role.access) == 0 && length(aws_iam_role.read) == 0
    error_message = "Without trusted_external_ids no role may be created, since nobody could assume it"
  }

  assert {
    condition     = length(aws_iam_user.default) == 1 && length(aws_iam_access_key.default) == 1
    error_message = "The IAM user and its access key must stay by default"
  }
}

run "access_role_trusts_service_roles_and_debug_sessions_with_a_team_id" {
  command = plan

  variables {
    trusted_external_ids = ["11111111-1111-1111-1111-111111111111", "22222222-2222-2222-2222-222222222222"]
  }

  assert {
    condition     = aws_iam_role.access[0].name == "purple-access-11111111-1111-1111-1111-111111111111"
    error_message = "The access role is named after the first team id"
  }

  assert {
    condition     = length(jsondecode(aws_iam_role.access[0].assume_role_policy).Statement) == 2
    error_message = "The trust policy must hold the AssumeRole and the TagSession statement"
  }

  assert {
    condition = jsondecode(aws_iam_role.access[0].assume_role_policy).Statement[0] == {
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { AWS = ["arn:aws:iam::731813700213:root"] }
      Condition = {
        StringEquals = {
          "sts:ExternalId" = ["11111111-1111-1111-1111-111111111111", "22222222-2222-2222-2222-222222222222"]
        }
        ArnLike = {
          "aws:PrincipalArn" = [
            "arn:aws:iam::731813700213:role/purple-service/*",
            "arn:aws:iam::731813700213:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_PurpleBucketDebug_????????????????",
          ]
        }
      }
    }
    error_message = "The access role must trust only the Purple service roles and the debug SSO role, with a listed team id"
  }

  assert {
    condition = jsondecode(aws_iam_role.access[0].assume_role_policy).Statement[1] == {
      Effect    = "Allow"
      Action    = "sts:TagSession"
      Principal = { AWS = ["arn:aws:iam::731813700213:root"] }
      Condition = {
        ArnLike = {
          "aws:PrincipalArn" = [
            "arn:aws:iam::731813700213:role/purple-service/*",
            "arn:aws:iam::731813700213:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_PurpleBucketDebug_????????????????",
          ]
        }
      }
    }
    error_message = "Session tags must not depend on the ExternalId, which the TagSession check may not see"
  }

  assert {
    condition     = aws_iam_role_policy_attachment.access[0].role == "purple-access-11111111-1111-1111-1111-111111111111"
    error_message = "The bucket policy must be attached to the access role"
  }
}

run "every_trusted_account_is_trusted_with_its_own_service_path" {
  command = plan

  variables {
    trusted_external_ids         = ["team-1"]
    trusted_account_ids          = ["111111111111", "222222222222"]
    trusted_service_role_path    = "/svc/"
    trusted_debug_principal_arns = []
  }

  assert {
    condition     = jsondecode(aws_iam_role.access[0].assume_role_policy).Statement[0].Principal.AWS == ["arn:aws:iam::111111111111:root", "arn:aws:iam::222222222222:root"]
    error_message = "Each trusted account must be a principal"
  }

  assert {
    condition = jsondecode(aws_iam_role.access[0].assume_role_policy).Statement[0].Condition.ArnLike["aws:PrincipalArn"] == [
      "arn:aws:iam::111111111111:role/svc/*",
      "arn:aws:iam::222222222222:role/svc/*",
    ]
    error_message = "Only the service roles under the path may assume the role once debug access is switched off"
  }
}

run "read_role_trusts_only_read_sessions_and_only_reads" {
  # The read policy names the bucket ARN, which is only known after apply
  command = apply

  variables {
    trusted_external_ids = ["team-1"]
  }

  assert {
    condition     = aws_iam_role.read[0].name == "purple-read-team-1"
    error_message = "The read role is named after the first team id"
  }

  assert {
    condition = jsondecode(aws_iam_role.read[0].assume_role_policy).Statement[0] == {
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { AWS = ["arn:aws:iam::731813700213:root"] }
      Condition = {
        ArnLike = {
          "aws:PrincipalArn" = ["arn:aws:iam::731813700213:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_PurpleBucketRead_????????????????"]
        }
      }
    }
    error_message = "The read role must trust only the read SSO role, without an ExternalId so the console can switch to it"
  }

  assert {
    condition = toset(flatten([
      for s in jsondecode(aws_iam_role_policy.read[0].policy).Statement : s.Action
    ])) == toset(["s3:ListBucket", "s3:ListBucketVersions", "s3:GetObject", "s3:GetObjectVersion"])
    error_message = "The read role may only list the bucket and read its objects and their earlier versions"
  }
}

run "read_role_can_be_switched_off" {
  command = plan

  variables {
    trusted_external_ids        = ["team-1"]
    trusted_read_principal_arns = []
  }

  assert {
    condition     = length(aws_iam_role.read) == 0 && length(aws_iam_role.access) == 1
    error_message = "trusted_read_principal_arns = [] removes only the read role"
  }
}

run "iam_user_can_be_switched_off" {
  command = plan

  variables {
    trusted_external_ids = ["team-1"]
    create_iam_user      = false
  }

  assert {
    condition     = length(aws_iam_user.default) == 0 && length(aws_iam_access_key.default) == 0 && length(aws_iam_user_policy_attachment.bucket) == 0
    error_message = "create_iam_user = false must remove the user, its key and its policy attachment"
  }

  assert {
    condition     = output.s3_access_key == null && output.s3_secret_key == null && output.s3_user_name == null
    error_message = "The key outputs must be null without an IAM user"
  }

  assert {
    condition     = length(aws_iam_role.access) == 1 && length(aws_iam_role_policy_attachment.access) == 1
    error_message = "The access role must stay without the IAM user"
  }
}

run "shared_bucket_needs_neither_user_nor_role" {
  command = plan

  variables {
    create_iam_user                  = false
    access_policy_attached_elsewhere = true
  }

  assert {
    condition     = length(aws_iam_user.default) == 0 && length(aws_iam_access_key.default) == 0 && length(aws_iam_user_policy_attachment.bucket) == 0
    error_message = "A bucket whose policy the consuming stack attaches to its own roles needs no IAM user"
  }

  assert {
    condition     = length(aws_iam_role.access) == 0 && length(aws_iam_role.read) == 0
    error_message = "Without trusted_external_ids no role may be created, also for a shared bucket"
  }
}

run "role_name_override_must_keep_the_prefix" {
  command = plan

  variables {
    trusted_external_ids = ["team-1"]
    bucket_role_name     = "my-bucket-role"
  }

  expect_failures = [var.bucket_role_name]
}

run "malformed_account_id_is_rejected" {
  command = plan

  variables {
    trusted_account_ids = ["7318137002"]
  }

  expect_failures = [var.trusted_account_ids]
}

run "wildcard_team_id_is_rejected" {
  command = plan

  variables {
    trusted_external_ids = ["*"]
  }

  expect_failures = [var.trusted_external_ids]
}

run "sso_role_without_region_segment_matches_the_default_pattern" {
  command = plan

  variables {
    trusted_external_ids = ["team-1"]
  }

  # ArnLike's * spans the region segment of the SSO role path, which instances in us-east-1 do not have
  assert {
    condition = alltrue([
      for arn in [
        "arn:aws:iam::731813700213:role/aws-reserved/sso.amazonaws.com/AWSReservedSSO_PurpleBucketDebug_0123456789abcdef",
        "arn:aws:iam::731813700213:role/aws-reserved/sso.amazonaws.com/eu-central-1/AWSReservedSSO_PurpleBucketDebug_0123456789abcdef",
        ] : anytrue([
          for p in jsondecode(aws_iam_role.access[0].assume_role_policy).Statement[0].Condition.ArnLike["aws:PrincipalArn"] :
          can(regex("^${replace(replace(replace(p, ".", "[.]"), "*", ".*"), "?", ".")}$", arn))
      ])
    ])
    error_message = "The debug pattern must match SSO roles with and without a region in their path"
  }
}

run "single_character_team_id_is_rejected" {
  command = plan

  variables {
    trusted_external_ids = ["a"]
  }

  expect_failures = [var.trusted_external_ids]
}

run "team_id_too_long_for_the_role_name_is_rejected" {
  command = plan

  variables {
    trusted_external_ids = ["a12345678901234567890123456789012345678901234567890"]
  }

  expect_failures = [var.trusted_external_ids]
}

run "empty_trusted_accounts_are_rejected" {
  command = plan

  variables {
    trusted_account_ids = []
  }

  expect_failures = [var.trusted_account_ids]
}

run "wildcard_debug_principal_is_rejected" {
  command = plan

  variables {
    trusted_debug_principal_arns = ["arn:aws:iam::731813700213:role/*"]
  }

  expect_failures = [var.trusted_debug_principal_arns]
}

run "wildcard_account_read_principal_is_rejected" {
  command = plan

  variables {
    trusted_read_principal_arns = ["arn:aws:iam::*:role/support"]
  }

  expect_failures = [var.trusted_read_principal_arns]
}

run "debug_principal_outside_the_trusted_accounts_is_rejected" {
  command = plan

  variables {
    trusted_external_ids         = ["team-1"]
    trusted_debug_principal_arns = ["arn:aws:iam::999999999999:role/debugger"]
  }

  expect_failures = [aws_iam_role.access]
}

run "role_name_override_without_team_ids_is_rejected" {
  command = plan

  variables {
    bucket_role_name = "purple-access-second-bucket"
  }

  expect_failures = [aws_iam_policy.bucket]
}

run "wildcard_path_in_debug_principal_is_rejected" {
  command = plan

  variables {
    trusted_debug_principal_arns = ["arn:aws:iam::731813700213:role/*/dev*"]
  }

  expect_failures = [var.trusted_debug_principal_arns]
}

run "read_role_name_override_without_read_principals_is_rejected" {
  command = plan

  variables {
    trusted_external_ids        = ["team-1"]
    trusted_read_principal_arns = []
    bucket_read_role_name       = "purple-read-second"
  }

  expect_failures = [aws_iam_policy.bucket]
}

run "upper_case_team_id_is_rejected" {
  command = plan

  variables {
    trusted_external_ids = ["1111AAAA-1111-1111-1111-111111111111"]
  }

  expect_failures = [var.trusted_external_ids]
}

run "iam_user_cannot_be_switched_off_without_a_role" {
  command = plan

  variables {
    create_iam_user = false
  }

  expect_failures = [aws_iam_policy.bucket]
}

run "short_wildcard_principal_is_rejected" {
  command = plan

  variables {
    trusted_debug_principal_arns = ["arn:aws:iam::731813700213:role/aws*"]
  }

  expect_failures = [var.trusted_debug_principal_arns]
}

run "wildcard_outside_the_sso_pattern_is_rejected" {
  command = plan

  variables {
    trusted_read_principal_arns = ["arn:aws:iam::731813700213:role/support-*"]
  }

  expect_failures = [var.trusted_read_principal_arns]
}

run "custom_permission_set_and_exact_roles_are_accepted" {
  command = plan

  variables {
    trusted_external_ids         = ["team-1"]
    trusted_debug_principal_arns = ["arn:aws:iam::731813700213:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_SupportDebug_????????????????", "arn:aws:iam::731813700213:role/ops/debugger"]
    trusted_read_principal_arns  = ["arn:aws:iam::731813700213:role/aws-reserved/sso.amazonaws.com/eu-central-1/AWSReservedSSO_SupportRead_????????????????"]
  }

  assert {
    condition     = length(aws_iam_role.read) == 1
    error_message = "a custom permission set pattern and exact role ARNs are valid principals"
  }
}

run "longer_permission_set_names_do_not_match" {
  command = plan

  variables {
    trusted_debug_principal_arns = ["arn:aws:iam::731813700213:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_SupportDebug_*"]
  }

  expect_failures = [var.trusted_debug_principal_arns]
}

run "read_principals_are_people_only" {
  command = plan

  variables {
    trusted_read_principal_arns = ["arn:aws:iam::731813700213:role/purple-service/importer"]
  }

  expect_failures = [var.trusted_read_principal_arns]
}

run "second_bucket_of_a_team_needs_both_role_names" {
  command = plan

  variables {
    trusted_external_ids = ["team-1"]
    bucket_role_name     = "purple-access-team-1-b"
  }

  expect_failures = [aws_iam_policy.bucket]
}

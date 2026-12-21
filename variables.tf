// ==========================================================================================================================
// S3
// ==========================================================================================================================

variable "bucket_name" {
  type = string
}

variable "bucket_region" {
  type    = string
  default = "eu-central-1"
}

variable "bucket_prefix" {
  type    = string
  default = ""
}

variable "bucket_iam_user_name" {
  type    = string
  default = null
}

variable "create_iam_user" {
  description = <<-EOT
    Create the IAM user with an access key for the bucket, as before the assumable roles. Switch it off once every
    client uses the access role; this removes the user, its key and the values of the s3_user_name, s3_access_key
    and s3_secret_key outputs.
  EOT
  type        = bool
  default     = true
  nullable    = false
}

variable "access_policy_attached_elsewhere" {
  description = <<-EOT
    The consuming stack attaches the bucket policy (s3_access_policy_arn) to its own roles, as for a shared bucket
    that serves no single team. Such a bucket needs neither the IAM user nor the access role, so create_iam_user =
    false then works without trusted_external_ids. Attach the policy to those roles before removing the user.
  EOT
  type        = bool
  default     = false
  nullable    = false
}

variable "trusted_account_ids" {
  description = "AWS accounts whose service roles and SSO sessions may assume the bucket roles. Defaults to the Purple account."
  type        = list(string)
  default     = ["731813700213"]
  nullable    = false

  validation {
    condition     = length(var.trusted_account_ids) > 0 && alltrue([for id in var.trusted_account_ids : can(regex("^[0-9]{12}$", id))])
    error_message = "trusted_account_ids must hold at least one 12-digit AWS account id."
  }
}

variable "trusted_external_ids" {
  description = <<-EOT
    Ids of the Purple teams that use the bucket, passed by Purple as ExternalId when assuming the access role. The roles
    are only created once this holds at least one id. The first id names the roles, so add further teams sharing
    the bucket at the end of the list.
  EOT
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    # STS requires an ExternalId of at least 2 characters, and the first id has to fit into a 64-character role name
    condition     = alltrue([for id in var.trusted_external_ids : can(regex("^[a-z0-9-]{2,50}$", id))])
    error_message = "trusted_external_ids must hold team ids of 2 to 50 lower-case letters, digits and dashes, as Purple passes them; ExternalId is compared case-sensitively."
  }
}

variable "trusted_service_role_path" {
  description = "IAM path of the service roles in the trusted accounts that may assume the access role."
  type        = string
  default     = "/purple-service/"
  nullable    = false

  validation {
    condition     = can(regex("^/([A-Za-z0-9_+=,.@-]+/)+$", var.trusted_service_role_path))
    error_message = "trusted_service_role_path must be an IAM path such as /purple-service/, without wildcards."
  }
}

variable "trusted_debug_principal_arns" {
  description = <<-EOT
    Principals in the trusted accounts that may assume the access role for debugging, besides the service roles.
    null trusts the SSO role of the PurpleBucketDebug permission set in each trusted account; [] removes debug
    access.
  EOT
  type        = list(string)
  default     = null

  validation {
    condition     = alltrue([for arn in coalesce(var.trusted_debug_principal_arns, []) : can(regex("^arn:aws:iam::[0-9]{12}:role/(([A-Za-z0-9_+=,.@-]+/)*[A-Za-z0-9_+=,.@-]+|aws-reserved/sso[.]amazonaws[.]com/([*]|[a-z0-9-]+/)?AWSReservedSSO_[A-Za-z0-9_+=,.@-]+_[?]{16})$", arn))])
    error_message = "trusted_debug_principal_arns must hold exact IAM role ARNs, or the SSO role pattern of one permission set (arn:aws:iam::<account id>:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_<permission set>_????????????????, one ? per character of the role's 16-character suffix); in ArnLike a * also matches across / and _."
  }
}

variable "trusted_read_principal_arns" {
  description = <<-EOT
    SSO roles in the trusted accounts that may assume the read role, which can only list and read the bucket. Only
    people may assume it, as it takes no ExternalId.
    null trusts the SSO role of the PurpleBucketRead permission set in each trusted account; [] removes the read
    role.
  EOT
  type        = list(string)
  default     = null

  validation {
    condition     = alltrue([for arn in coalesce(var.trusted_read_principal_arns, []) : can(regex("^arn:aws:iam::[0-9]{12}:role/aws-reserved/sso[.]amazonaws[.]com/([*]|[a-z0-9-]+/)?AWSReservedSSO_[A-Za-z0-9_+=,.@-]+_[?]{16}$", arn))])
    error_message = "trusted_read_principal_arns must hold SSO role patterns of one permission set each (arn:aws:iam::<account id>:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_<permission set>_????????????????): the read role takes no ExternalId, so it must only trust people."
  }
}

variable "bucket_role_name" {
  description = "Name of the access role. Defaults to purple-access-<first team id>. Purple can only assume roles named purple-access-*."
  type        = string
  default     = null

  validation {
    condition     = var.bucket_role_name == null || can(regex("^purple-access-[A-Za-z0-9_+=,.@-]{1,50}$", var.bucket_role_name))
    error_message = "bucket_role_name must start with purple-access- and be at most 64 characters long."
  }
}

variable "bucket_read_role_name" {
  description = "Name of the read role. Defaults to purple-read-<first team id>."
  type        = string
  default     = null

  validation {
    condition     = var.bucket_read_role_name == null || can(regex("^purple-read-[A-Za-z0-9_+=,.@-]{1,52}$", var.bucket_read_role_name))
    error_message = "bucket_read_role_name must start with purple-read- and be at most 64 characters long."
  }
}

variable "bucket_additional_cloudfront_arns" {
  type     = list(string)
  default  = []
  nullable = false

  validation {
    # S3 treats a bucket policy whose AWS:SourceArn holds a wildcard or a policy variable as public,
    # and the bucket's public access block refuses it once bucket_block_public_access is on. The rule
    # applies whatever the switch says, so turning it on later cannot break the policy; anything else
    # that is not a distribution ARN would match no distribution
    condition     = alltrue([for arn in var.bucket_additional_cloudfront_arns : can(regex("^arn:aws[a-z-]*:cloudfront::[0-9]{12}:distribution/[A-Z0-9]+$", arn))])
    error_message = "bucket_additional_cloudfront_arns must hold exact CloudFront distribution ARNs, without wildcards or policy variables."
  }
}

variable "public_key_prefixes" {
  description = <<-EOT
    Key prefixes of public objects, each ending in "/" and without a leading "/", e.g. "team-1/public/".
    The module's distribution serves them without a signed URL, and every CloudFront distribution of the
    bucket's account may read them through origin access control, together with the resized copies the
    Tachyon Lambda@Edge stores under "resized/". This lets another distribution of the account, for
    example one that serves a website on its own domain, deliver these objects without its ARN being
    known to this module. Prefixes are matched literally, so the grant stays limited to exactly these
    prefixes; "resized/" is not allowed, as it would expose the resized copies of every object. Each
    prefix adds a cache behaviour, which counts against the distribution's CloudFront quota.
  EOT
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    # A wildcard would widen the grant beyond the prefix the caller named; a leading "/" or a missing
    # trailing "/" would make the path pattern and the policy resource match other keys than intended.
    # Only characters CloudFront accepts in a path pattern, so plan already rejects what apply would.
    condition = alltrue([
      for prefix in var.public_key_prefixes :
      can(regex("^[A-Za-z0-9_.~-][A-Za-z0-9_.~/-]*/$", prefix)) && !startswith(prefix, "resized/") &&
      # Viewers collapse dot and empty segments, so such a pattern never matches a request, while the
      # grant would cover those literal keys; CloudFront limits a path pattern to 255 characters
      !can(regex("(^|/)\\.{1,2}/|//", prefix)) && length(prefix) < 255
    ])
    error_message = "public_key_prefixes must hold key prefixes shorter than 255 characters, of letters, digits and _ . ~ - / ending in \"/\", without a leading \"/\", without empty, \".\" or \"..\" segments, and not under \"resized/\"."
  }

}

variable "bucket_block_public_access" {
  description = <<-EOT
    Switches ignore_public_acls, block_public_policy and restrict_public_buckets of the bucket's S3 Block
    Public Access together. When true, S3 ignores every public object ACL (also on existing objects),
    refuses a public bucket policy and limits one attached outside Terraform to this account, so no public
    access remains. It is on by default. Set it to false on a bucket whose uploaders still send public-read
    object ACLs or whose readers still use the resulting S3 URLs: S3 then honours public ACLs again.
    block_public_acls stays false either way: with it S3 rejects a public-read upload instead of ignoring it.
  EOT
  type        = bool
  default     = true
  nullable    = false
}

variable "bucket_automatic_cleanup_enabled" {
  type    = bool
  default = true
}

variable "bucket_automatic_cleanup_days" {
  description = <<-EOT
    How many days a non-current object version - one that has been overwritten or deleted - is kept
    before it expires. This is the window in which an overwrite or deletion can be undone.

    Versioning stores roughly the monthly overwrite volume times (days / 30) in non-current versions.
    Versions above bucket_noncurrent_version_transition_min_size move to Glacier Instant Retrieval,
    whose 90-day minimum storage duration this default matches; a shorter value still expires them on
    time, but they are billed for 90 days.
  EOT
  type        = number
  default     = 90
}

variable "bucket_noncurrent_version_transition_min_size" {
  description = <<-EOT
    Size in bytes above which a non-current version is moved to Glacier Instant Retrieval. Smaller
    versions stay in the class they had while current.

    Each move costs a lifecycle transition request (about $0.02 per 1,000), which a version only earns
    back through the storage saving if it is large enough. The saving depends on the retention: over
    the default 90 days it is about $0.035/GB against Intelligent-Tiering, which puts the break-even
    at roughly 0.35-0.55 MB. With a shorter bucket_automatic_cleanup_days the saving shrinks, because
    Glacier Instant Retrieval bills a minimum of 90 days - at 35 days the break-even is about 1.5 MB.
  EOT
  type        = number
  default     = 524288
}

variable "bucket_automatic_cleanup_multipart_upload_days" {
  description = "How many days should aborted multipart uploads be kept"
  type        = number
  default     = 7
}

// ==========================================================================================================================
// Tachyon
// ==========================================================================================================================

variable "tachyon_memory_size" {
  description = <<-EOT
    Memory in MB for the Tachyon image-resizing Lambda@Edge. Raise this for buckets holding unusually large
    originals: Lambda CPU scales with memory, so it governs both out-of-memory kills and resize duration.
    512 MB is not enough for larger source images.
  EOT
  type        = number
  default     = 2048
}

// ==========================================================================================================================
// Cloudfront
// ==========================================================================================================================

variable "cloudfront_comment" {
  type    = string
  default = null
}

variable "cloudfront_price_class" {
  type    = string
  default = "PriceClass_100"
}

variable "cloudfront_domain" {
  type    = string
  default = ""
}

variable "cloudfront_minimum_protocol_version" {
  type    = string
  default = "TLSv1.2_2021"
}

variable "cloudfront_viewer_protocol_policy" {
  description = <<-EOT
    How CloudFront answers a plain HTTP viewer request, for every cache behavior of the distribution.

    The default redirects to HTTPS. Purple never issues HTTP URLs - signed CDN URLs are built with an
    `https://` scheme - so a request that arrives over HTTP comes from a third party, an old hardcoded
    link, or an absolute `http://` asset URL inside older content. Those keep working through the 301
    at the cost of one extra round trip, while a signed URL that would otherwise have travelled in
    cleartext - signature included, replayable until it expires - no longer does.

    `https-only` answers HTTP with 403 instead of redirecting, which breaks those callers rather than
    carrying them over; use it only for a distribution known to have none. `allow-all` was the default
    before 0.1.15 and is what to set if a legacy client turns out not to follow the redirect.
  EOT
  type        = string
  default     = "redirect-to-https"

  validation {
    condition     = contains(["redirect-to-https", "https-only", "allow-all"], var.cloudfront_viewer_protocol_policy)
    error_message = "Must be one of redirect-to-https, https-only, allow-all."
  }
}

variable "cloudfront_cors_allow_origins" {
  type    = list(string)
  default = null
}

variable "cloudfront_public_web" {
  type    = bool
  default = false
}

variable "cloudfront_logging_config" {
  description = "The logging configuration that controls how logs are written to your distribution (maximum one)."
  type        = any
  default     = null
}

variable "cloudfront_exclude_tracking_params" {
  description = "Exclude common third-party click-tracking parameters (utm_*, fbclid, gclid, etc.) from the CloudFront cache key to improve cache hit rates for social media traffic. The attribution parameters (appId, platform) are always excluded from the cache key and are not affected by this toggle."
  type        = bool
  default     = false
}

variable "cloudfront_additional_public_key_ids" {
  description = <<-EOT
    IDs of existing CloudFront public keys to trust alongside the key this module creates. They are
    added to the module's key group, so every cache behavior that requires signed URLs accepts them.
    The keys stay unmanaged - only their IDs are referenced - so a key shared with other distributions
    is never owned by this module's state.

    Set this when adopting the module for a distribution that already serves signed URLs. CloudFront
    verifies a signed URL by looking up the `Key-Pair-Id` it carries among the keys in the key groups
    attached to the behavior, so a newly created key is a different key even when its material is
    byte-identical to the one in use: without listing the existing ID here, every URL signed with it is
    rejected from the moment the distribution deploys, until whoever issues those URLs has been moved
    to the new key. Listing it keeps both valid and makes that move a separate, reversible step.

    CloudFront allows 5 public keys per key group and the module already uses one of them, so at most
    four IDs fit here.
  EOT
  type        = list(string)
  default     = []
}

// ==========================================================================================================================
// ACM
// ==========================================================================================================================

variable "manage_certificate" {
  type    = bool
  default = true
}

variable "acm_certificate_name" {
  type    = string
  default = null
}

variable "acm_certificate_arn" {
  type    = string
  default = null
}

variable "acm_zone_id" {
  type    = string
  default = null
}

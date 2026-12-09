// ==========================================================================================================================
// S3
// ==========================================================================================================================

output "s3_bucket_id" {
  value = module.bucket.s3_bucket_id
}

output "s3_bucket_bucket_domain_name" {
  value = module.bucket.s3_bucket_bucket_domain_name
}

output "s3_bucket_bucket_regional_domain_name" {
  value = module.bucket.s3_bucket_bucket_regional_domain_name
}

output "s3_bucket_region" {
  value = module.bucket.s3_bucket_region
}

output "s3_bucket_arn" {
  value = module.bucket.s3_bucket_arn
}
output "s3_bucket_hosted_zone_id" {
  value = module.bucket.s3_bucket_hosted_zone_id
}

output "s3_bucket_public_access_block" {
  description = "The bucket's S3 Block Public Access flags as configured by bucket_block_public_access"
  value       = local.bucket_public_access_block
}

output "s3_user_name" {
  description = "Name of the bucket's IAM user, null with create_iam_user = false"
  value       = one(aws_iam_user.default[*].name)
}

output "s3_access_key" {
  description = "Access key id of the bucket's IAM user, null with create_iam_user = false"
  value       = one(aws_iam_access_key.default[*].id)
}

output "s3_secret_key" {
  description = "Secret access key of the bucket's IAM user, null with create_iam_user = false"
  value       = one(aws_iam_access_key.default[*].secret)
  sensitive   = true
}

output "s3_role_arn" {
  description = "ARN of the role Purple assumes for bucket access, null without trusted_external_ids"
  value       = one(aws_iam_role.access[*].arn)
}

output "s3_read_role_arn" {
  description = "ARN of the read-only role, null without trusted_external_ids or with trusted_read_principal_arns = []"
  value       = one(aws_iam_role.read[*].arn)
}

output "s3_access_policy_arn" {
  value = aws_iam_policy.bucket.arn
}

// ==========================================================================================================================
// Cloudfront
// ==========================================================================================================================

output "cloudfront_distribution_id" {
  value = module.default_cloudfront.cloudfront_distribution_id
}

output "cloudfront_distribution_arn" {
  value = module.default_cloudfront.cloudfront_distribution_arn
}

output "cloudfront_unsigned_path_patterns" {
  description = "Path patterns the distribution serves without a signed URL, public_key_prefixes included"
  value       = module.default_cloudfront.cloudfront_unsigned_path_patterns
}

output "cloudfront_distribution_domain_name" {
  value = module.default_cloudfront.cloudfront_distribution_domain_name
}

output "cloudfront_distribution_hosted_zone_id" {
  value = module.default_cloudfront.cloudfront_distribution_hosted_zone_id
}

output "cloudfront_public_key_id" {
  value = aws_cloudfront_public_key.purple.id
}

output "cloudfront_key_group_id" {
  value = aws_cloudfront_key_group.default.id
}

output "cloudfront_cache_policy_id" {
  value = aws_cloudfront_cache_policy.s3.id
}

output "cloudfront_origin_request_policy_id" {
  value = aws_cloudfront_origin_request_policy.s3.id
}

// ==========================================================================================================================
// Lambdas
// ==========================================================================================================================

output "tachyon_qualified_arn" {
  value = module.lambdas.tachyon_qualified_arn
}

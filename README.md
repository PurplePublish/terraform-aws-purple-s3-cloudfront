# Purple Cloudfront Terraform module

This module sets up a S3 bucket and Cloudfront distribution suitable for content distribution with [Purple](https://purplepublish.com).

It optionally supports a custom domain setup for Cloudfront, e.g. cdn.example.com, and configures a suitable certificate using AWS ACM.

## Bucket configuration

* Public access block (on by default): public object ACLs are ignored and public bucket policies refused (S3 Block
  Public Access), so objects are not publicly readable from the S3 endpoint. Set `bucket_block_public_access = false`
  only for a bucket whose uploaders still send public-read ACLs or whose readers still use the resulting S3 URLs:
  an object with a public-read ACL is then readable straight from the S3 endpoint, without CloudFront or a signed
  URL. The switch covers `ignore_public_acls`, `block_public_policy` and
  `restrict_public_buckets`; `block_public_acls` stays false either way, since with it S3 rejects a public-read
  upload instead of ignoring its ACL. The configured flags are the `s3_bucket_public_access_block` output.
* Access allowed for Cloudfront distribution
* Versioned; current versions in Intelligent-Tiering, non-current versions above 512 KiB in Glacier
  Instant Retrieval and, with automatic cleanup enabled, expired after 90 days
  (`bucket_automatic_cleanup_days`)

## Access for Purple

Purple writes to the bucket and runs text-to-speech (Amazon Polly) into it. It does so by assuming a role in the
bucket's account, so no long-lived credentials leave the account:

* `purple-access-<team id>` holds the bucket policy (`s3_access_policy_arn`). It trusts the accounts in
  `trusted_account_ids` (the Purple account by default), but only their service roles under
  `trusted_service_role_path` (`/purple-service/`) and the SSO role of the `PurpleBucketDebug` permission set, which
  Purple developers use to debug with exactly the rights of the services. Role sessions show up in this account's
  CloudTrail under the assuming role or person; object reads and writes only with S3 data events enabled on a trail.
* `purple-read-<team id>` can only list the bucket and read its objects, earlier versions included. It trusts only the SSO role of the
  `PurpleBucketRead` permission set, for Purple support.

The access role requires the caller to pass one of `trusted_external_ids` as ExternalId. Set it to the id of your
Purple team; the roles are only created once it is set. Purple always passes the id of the team it acts for, so
another Purple customer cannot be made to reach this bucket. The read role needs no ExternalId, as only people
assume it, so it can also be opened with the console's "Switch role" (account id, role name `purple-read-<team id>`).
The role cannot list the account's buckets, so open the bucket directly at
`https://s3.console.aws.amazon.com/s3/buckets/<bucket name>`. Give Purple the `s3_role_arn` output.

* **Bucket shared by several teams:** append each further team id to `trusted_external_ids`. The first id names the
  roles, so changing or reordering it replaces both roles and changes their ARNs. The deploy policy then needs the
  role ARNs of both the old and the new first id for that apply, since the old roles are deleted first.
* **Several buckets for one team in one account:** set `bucket_role_name` and `bucket_read_role_name` in all but one
  of them. Purple can only assume roles whose name starts with `purple-access-`.
* **Opting out of debug or support access:** `trusted_debug_principal_arns = []` leaves only the services on the
  access role; `trusted_read_principal_arns = []` removes the read role.

Debug access from a Purple SSO login with the `PurpleBucketDebug` permission set, as an `~/.aws/config` profile:

```ini
[profile bucket-debug]
source_profile = <your SSO profile>
role_arn       = <s3_role_arn>
external_id    = <team id>
```

Read access with the `PurpleBucketRead` permission set works the same with `role_arn = <s3_read_role_arn>` and no
`external_id`, or with the console's "Switch role".

### Moving from the access key to the role

Until now the module created an IAM user with an access key, handed to Purple through the `s3_access_key` and
`s3_secret_key` outputs. The user stays for now (`create_iam_user = true`):

1. Set `trusted_external_ids` and apply. This only adds the roles.
2. Give Purple the `s3_role_arn` output. Purple prefers the role and only falls back to the key while it exists.
3. Once Purple confirms the switch, set `create_iam_user = false` and apply. This deletes the user and its key; the
   key outputs become `null`. Remove first whatever was added to the user outside Terraform (further access keys, a
   login profile, MFA devices, other policies), or IAM refuses to delete it.

A later major release switches `create_iam_user` off by default.

A shared bucket that serves no single team, whose consuming stack attaches the bucket policy (`s3_access_policy_arn`)
to its own roles, needs neither the user nor the access role. Attach the policy to those roles first, then set
`access_policy_attached_elsewhere = true` and `create_iam_user = false`, which then works without
`trusted_external_ids`. Without the flag the module refuses to remove the user while no role replaces it.

## Cloudfront configuration

* Default access using signed URLs
* HTTP viewer requests are redirected to HTTPS (configurable via `cloudfront_viewer_protocol_policy`)
* Following paths are publicly accessible:
    * \*/thumbnails/\*
    * /public/\*
    * every prefix in `public_key_prefixes`, e.g. `team-1/assets/` serves /team-1/assets/\* (the
      `cloudfront_unsigned_path_patterns` output lists all of them). A prefix under /public/ or /tts/, such as
      `public/assets/team-1/`, is already served by that behaviour and gets no behaviour of its own
* Objects under `public_key_prefixes` may also be read by every other CloudFront distribution of the bucket's
  account through origin access control, so a distribution created outside this module (for example one serving a
  website on its own domain) can deliver them with an S3 origin for this bucket. The grant is bound to the account
  with `AWS:SourceAccount`, which keeps the bucket policy non-public. When such a distribution attaches the
  Tachyon Lambda@Edge, its origin needs the `X-AWS-S3-REGION` and `X-AWS-S3-BUCKET` custom headers and no origin
  path: Tachyon reads the object under the request path, so the URL path must be the object key. Route only the
  `public_key_prefixes` path patterns to the bucket there. Tachyon reads the original with its own role, stores the
  resized copy under `resized/` and has CloudFront fetch that copy through origin access control, which the grant
  only allows for `resized/<prefix>*`: a resizing request on any other path answers 403 after Tachyon has already
  resized and stored a copy, so routing it only costs Lambda time and S3 writes.
* Other components may look this grant up in the bucket policy to tell whether the module already grants the
  public prefixes: by its Sid `AllowAccountCloudFrontReadPublicKeys` and its resource ARNs
  `arn:aws:s3:::<bucket>/<prefix>*`. Treat both as part of the module's interface.

## Migration from manual setup

Add module to Terraform configuration, adjust values to match current names and then execute `terraform plan`.
For each new resource perform `terraform import`. After all existing resources are imported, check `terraform plan`
again for any changes. If everything looks correct, apply changes with `terraform apply`.

If the distribution already serves signed URLs, set `cloudfront_additional_public_key_ids` to the IDs of the
public keys it trusts today before applying. This module always creates its own public key, and CloudFront
verifies a signed URL by looking up the `Key-Pair-Id` it carries among the keys in the key groups attached to
the behavior - so the new key does not stand in for the old one, even when the key material is identical.
Listing the existing IDs keeps URLs signed with them valid across the apply. Whoever issues those URLs can then
be moved to the key this module creates - its ID is the `cloudfront_public_key_id` output - as a separate step,
after which the IDs can be dropped from the list again.

## Required IAM permissions

[`deploy-policy-cdn.json`](deploy-policy-cdn.json) and [`deploy-policy-iam.json`](deploy-policy-iam.json) are
identity policies covering everything this module creates, reads, updates and destroys. Attach both to the principal
that runs `terraform plan` and `terraform apply`. The IAM grants are kept in their own file so they can be reviewed
and bounded separately; see below.

Replace every `BUCKET_NAME` with the value of `bucket_name` and every `TEAM_ID` with the first entry of
`trusted_external_ids` before using them. The Tachyon Lambda function, its role
and log group, the IAM user and its policy are all named after the bucket, and the access and read roles after the
team id, so the policies are scoped to those exact names. Buckets of different teams therefore need their own copies. An unedited copy fails closed: `BUCKET_NAME` matches no real resource, so it is denied rather than granted
too much. On an existing stack that already fails at `plan`; on a new one `apply` can first create some of the
CloudFront policies, keys and the certificate, which are not name-scoped, before it is denied on the bucket. If `bucket_iam_user_name` is set, use that value in the two `user/` ARNs and the bucket name everywhere
else; if `bucket_role_name` or `bucket_read_role_name` is set, use it in the matching `role/` ARNs. Each file stays well under the 6,144-character limit for managed policies with any valid bucket name. Listing
several buckets in one copy can exceed it, so use one pair of copies per bucket.

Keep the names exact. A prefix such as `role/tachyon-*` matches the Tachyon roles of every other bucket in the
account, and `role/tachyon-BUCKET_NAME*` those of every bucket whose name starts with this one. Either would let the
principal rewrite those roles' trust and inline policies.

Some grants are easy to get wrong:

* `lambda:EnableReplication` and `lambda:DisableReplication` on the function version are needed by whoever creates
  or updates the *distribution*, because associating a Lambda@Edge function replicates it. Without them the function
  and the distribution both plan cleanly and `CreateDistribution` / `UpdateDistribution` then fails.
* `lambda:ListTags` never shows up as a call of its own: `GetFunction` returns the function's tags only to a principal
  that is allowed it. Without it the tags read back empty, and with provider `default_tags` every plan shows a tag diff
  that no apply clears.
* `iam:ListGroupsForUser` is called on every destroy of the IAM user, whether or not `force_destroy` is set.
* Without the IAM user (`create_iam_user = false`) the `BucketUser` and `AttachOnlyBucketPolicyToUser` statements
  are only needed for the one apply that deletes it. Without `trusted_external_ids` the three role statements (`BucketRoles`,
  `ReadRoleInlinePolicy`, `AttachOnlyBucketPolicyToAccessRole`) are not needed.
* The Lambda function, its log group and the ACM certificate are always in `us-east-1`, whatever `bucket_region` is.
  A principal fenced with an `aws:RequestedRegion` condition needs `us-east-1` in addition to the bucket's region.
* There is no `lambda:DeleteFunction`. The Tachyon function is kept on destroy (`skip_destroy`) and has to be deleted
  by hand once CloudFront has removed its replicas, see the comment in `modules/lambdas/tachyon.tf`.

Some statements stay on `*` or on a wildcard ID. CloudFront distributions, policies, keys and key groups get IDs
generated at creation, so they cannot be named in advance. `acm:RequestCertificate` creates a certificate that has no
ARN yet, and `logs:DescribeLogGroups` is an account-wide list call. The ACM statement therefore covers every
certificate in `us-east-1`, including `acm:DeleteCertificate` on certificates used by other distributions, and the
Route 53 grant covers every hosted zone; with a custom domain the latter can be narrowed to `acm_zone_id`, and without
one the ACM and Route 53 statements can be removed.

`iam:CreateUser`, `iam:CreateAccessKey` and `iam:CreatePolicy` in `deploy-policy-iam.json` remain powerful even when
scoped to the bucket's names: the principal chooses the content of the policy it creates, so it can mint credentials
with any permissions it can write. Attaching is limited to the module's own `s3-` policy, which rules out attaching an
existing managed policy such as `AdministratorAccess`, but not writing an equivalent one. The same applies to the
bucket roles: with `iam:UpdateAssumeRolePolicy` on them the principal can make them trust any principal, and with
`iam:PutRolePolicy` on the read role it can give that role any inline policy. The access role gets no inline policy,
so the principal may only attach the `s3-` policy to it. The same holds for the
Tachyon role: with `iam:UpdateAssumeRolePolicy` and `iam:PutRolePolicy` on it, the principal can make the role trust
itself and give it any inline policy, and with `lambda:UpdateFunctionCode` it can run any code under it. Where that
matters, additionally require a permissions boundary on the created user and run the deploy policies only from a
principal that is trusted with those rights anyway, such as a CI role limited to reviewed changes.

Not covered:

* `cloudfront_logging_config` with an S3 log bucket additionally needs `s3:GetBucketAcl` and `s3:PutBucketAcl` on
  that log bucket.
* Upgrading a stack from a version before 0.3.0 deletes the signed-cookie function `purple-web-BUCKET_NAME`, its
  role, log group and Parameter Store keys. These policies do not cover that; run that one apply with the principal
  that created them.

While the IAM user exists, its access key secret is stored in the Terraform state in plain text, so the state
backend's encryption and access control are part of this module's security.

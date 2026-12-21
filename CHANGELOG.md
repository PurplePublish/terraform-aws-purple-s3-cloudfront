# Changelog

All notable changes to `terraform-aws-purple-s3-cloudfront` are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
Entries are derived from the Git tags of this repository.

> Note: releases up to `v0.0.39` were tagged with a `v` prefix; from `0.0.40`
> onward the prefix was dropped.

## [0.8.0] - 2026-12-21
### Changed
- The Tachyon Lambda@Edge runs on the `nodejs24.x` runtime, with Tachyon r64, the first build made on Node.js 24.
  Its handler is async, which Node.js 24 requires. Applying this publishes a new function version and moves every
  distribution of the stack to it; CloudFront keeps serving the old version from its replicas until they update.

## [0.7.2] - 2026-12-21
### Added
- `access_policy_attached_elsewhere` (default `false`) for a shared bucket whose consuming stack attaches the bucket
  policy (`s3_access_policy_arn`) to its own roles: `create_iam_user = false` then works without
  `trusted_external_ids`, so such a bucket can drop its IAM user without getting access roles nobody assumes. Without
  it the module still refuses to remove the user while no role replaces it.

## [0.7.1] - 2026-12-21
### Fixed
- The cache and origin request policies no longer forward the parameters of a CloudFront signed URL (`Expires`,
  `Signature`, `Key-Pair-Id`, `Policy`) to the origin. On an unsigned behaviour (`public/*`, `tts/*`, the
  thumbnails, `public_key_prefixes`, and the web package paths with `cloudfront_public_web`) they reached S3, which
  answers a signed URL there with 400 "Only one auth mechanism allowed". Signed behaviours are unchanged: CloudFront
  drops these parameters there anyway.

## [0.7.0] - 2026-12-09
### Added
- An assumable role, `purple-access-<team id>`, replaces the IAM user's access key as the way Purple reaches the
  bucket. It holds the bucket policy and trusts the accounts in `trusted_account_ids` (the Purple account by
  default), restricted to their service roles under `trusted_service_role_path` (`/purple-service/`) and to the SSO
  role of the `PurpleBucketDebug` permission set, and only with one of `trusted_external_ids` (Purple team ids) as
  ExternalId. The trust allows `sts:TagSession` in a statement of its own, which a caller with transitive session tags, such as an EKS Pod
  Identity role, needs to chain into it. `trusted_debug_principal_arns = []` removes the debug access. Its ARN is the `s3_role_arn` output.
- A read-only role, `purple-read-<team id>`, that can only list the bucket and read its objects (earlier versions included), assumable from the
  SSO role of the `PurpleBucketRead` permission set. It needs no ExternalId, so the console's "Switch role" works for
  it, and trusts only SSO roles. `trusted_read_principal_arns = []` removes it. Custom debug principals are exact
  role ARNs or the SSO role pattern of one permission set, read principals only the latter. Its ARN is the `s3_read_role_arn` output.
- Both roles are only created once `trusted_external_ids` is set, so applying this version without it changes
  nothing. Their names can be overridden with `bucket_role_name` and `bucket_read_role_name`, keeping the
  `purple-access-` and `purple-read-` prefixes.
- `create_iam_user` (default `true`) switches the IAM user, its access key and its policy attachment off. The
  `s3_user_name`, `s3_access_key` and `s3_secret_key` outputs are then `null`. A later major release switches it off
  by default.
- `deploy-policy-iam.json` covers the two roles, with a `TEAM_ID` placeholder next to `BUCKET_NAME`.
### Changed
- The IAM user, its access key and its policy attachment move to index `[0]` in the state. `moved` blocks carry them
  over, so the existing key is kept.

## [0.6.0] - 2026-11-20
### Added
- `public_key_prefixes` lists key prefixes of public objects, e.g. `public/assets/team-1/`. The module's distribution serves
  them without a signed URL, and every CloudFront distribution of the bucket's account may read them, and their
  Tachyon-resized copies under `resized/`, through origin access control. Another distribution of the account, for
  example one serving a website on its own domain, can then deliver these objects without its ARN being known to the
  module. Those distributions get no listing permission, so a missing object answers 403 there. The grant is bound
  to the exact account (`AWS:SourceAccount`), so the bucket policy stays non-public and is accepted with
  `bucket_block_public_access` on. Prefixes are matched literally; wildcards are rejected. Each prefix adds a
  cache behaviour, unless the built-in `public/*` or `tts/*` behaviour already serves it.
- `cloudfront_unsigned_path_patterns` output: the path patterns the distribution serves without a signed URL.

## [0.5.0] - 2026-11-11
### Added
- `bucket_block_public_access` switches `ignore_public_acls`, `block_public_policy` and `restrict_public_buckets` of
  the bucket together, and the `s3_bucket_public_access_block` output reports the flags as configured.
  `block_public_acls` stays false either way. It defaults to `true`, the lock-down from 0.4.0, so callers on 0.4.0
  are unchanged. Setting it to `false` gives the behaviour from before 0.4.0, with public-read object ACLs honoured
  again, for buckets whose uploaders still send them.

## [0.4.0] - 2026-11-04
### Added
- `deploy-policy-cdn.json` and `deploy-policy-iam.json`, identity policies with the permissions needed to plan, apply
  and destroy this module, documented in the README under "Required IAM permissions". They are scoped to the exact
  resource names the module derives from `bucket_name`, written as a `BUCKET_NAME` placeholder that has to be
  replaced before use, so an unedited copy grants nothing on those resources instead of everything that shares a name
  prefix. The read set follows the calls the AWS provider makes on refresh, including the S3 Control
  `ListTagsForResource` call used for bucket tags, and the update path includes `lambda:EnableReplication`, which
  associating a Lambda@Edge function with a distribution requires. The IAM grants (user, access key, policy and
  function role) are in their own file so they can be reviewed and bounded on their own; together the two files come
  close to the 6,144-character limit for a managed policy.
### Changed
- Reduce the Tachyon Lambda@Edge role's S3 access to what Tachyon does: `s3:ListBucket` on the
  bucket, `s3:GetObject` on its objects and `s3:PutObject` under `resized/`. It no longer holds
  `s3:DeleteObject`, `s3:PutObjectAcl`, `s3:GetObjectAcl` or the multipart actions on the whole
  bucket, and five bucket-level actions that were granted on the object ARN, and so granted nothing,
  are gone. A bug or a compromise in the resizer can no longer delete, overwrite or publish customer
  content.
- Update Tachyon to r56, which writes resized images without the `public-read` ACL. Resized
  objects written from now on are readable only through CloudFront; those written before keep their
  `public-read` ACL, which S3 ignores once the public access block below is applied. **During the rollout, the reduced policy can take effect while edge replicas
  still run the previous build, whose cache writes then fail. A resized URL first requested at such
  an edge in that window gets the original, full-size image, and CloudFront keeps it cached under
  that URL for the original's max-age. Invalidate the affected paths if that matters.**
- **Breaking:** enable `ignore_public_acls`, `block_public_policy` and `restrict_public_buckets` on
  the bucket. Content was meant to be reachable only through CloudFront, but object ACLs are
  evaluated separately from the bucket policy, so an object with a `public-read` ACL could be
  fetched straight from the S3 endpoint, without a signed URL. S3 now ignores every public ACL,
  refuses a public bucket policy and limits one attached outside Terraform to this account.
  **Applying this makes every object unreadable directly from S3, including new uploads that send
  `public-read` and older objects that carry it; through CloudFront nothing changes.** Anything
  that links to objects with a plain S3 URL, for example one built from the
  `s3_bucket_bucket_domain_name` or `s3_bucket_bucket_regional_domain_name` output, gets 403. This
  includes Purple Manager's bucket access check for a bucket definition without a read endpoint: it
  uploads a `public-read` test file and reads it back unsigned from S3, so the check fails, and with
  it enabling and publishing git apps, cloning them, moving teams with git apps and bucket
  migration. Set the bucket definition's read endpoint to the CloudFront domain before applying;
  Purple Manager then checks through CloudFront instead.
  `block_public_acls` stays off and ACLs stay enabled, so uploads that still send `public-read` are
  accepted; their ACL is ignored.
- **Breaking:** `bucket_additional_cloudfront_arns` now accepts only exact distribution ARNs. A
  wildcard or policy variable would make the bucket policy public, which the public access block
  refuses; any other value would match no distribution.
- Declare Terraform 1.5.7 as the minimum version, which the sub-modules already required.
- **Breaking:** narrow the Polly statement of the per-bucket app user policy `s3-<bucket>` from
  `polly:*` to `polly:StartSpeechSynthesisTask` and `polly:GetSpeechSynthesisTask`, the only two
  calls the TTS path makes. `polly:*` on `*` also allowed `PutLexicon` and `DeleteLexicon`, which are
  account-wide and shared by every tenant. **Applying this changes the IAM policy in place, no
  resource is replaced, but any other Polly call (for example `SynthesizeSpeech`, or lexicon access)
  now fails with `AccessDenied`. Check TTS synthesis on a non-production bucket before rolling it
  out.**
- Allow `s3:AbortMultipartUpload` for the app user, so a client can clean up its own failed or
  cancelled multipart upload instead of leaving the parts to the incomplete-upload lifecycle rule.

## [0.3.0] - 2026-10-01
### Removed
- Remove the signed-cookies Lambda@Edge function (`purple-web-<bucket_name>`), its IAM role, log
  group and SSM parameters, its CloudFront public key, and the `cookies_qualified_arn` and
  `cloudfront_public_key_id` outputs of the `lambdas` sub-module. The root module's
  `cloudfront_public_key_id` output (the module's own signing key) is unchanged. The key group now
  holds one key of its own, so `cloudfront_additional_public_key_ids` takes up to four IDs. Nothing
  has attached the function to a distribution since 0.0.40: web content (`*.pkar/web/*`) is served
  without signatures, from a distribution with `cloudfront_public_web = true`. Its public key was
  still in the trusted key group, so the private key in SSM could sign URLs for the whole
  distribution. **Applying this deletes those resources and removes the key from the key group; URLs
  signed with that key stop working.**

## [0.2.1] - 2026-10-01
### Changed
- Keep the Tachyon Lambda@Edge function when the stack is destroyed (`skip_destroy`). CloudFront
  keeps replicas of an edge function for hours after its distribution is deleted, and until they are
  gone the function cannot be deleted, so `terraform destroy` failed on it. The destroy now only
  removes it from the state; delete it by hand once the replicas are gone, or close the account.
  Until then, re-creating the stack with the same `bucket_name` in the same account fails because the
  function still exists. **This only takes effect after one regular apply with this version, because
  the provider reads `skip_destroy` from the state at destroy time: a stack that goes straight from
  an older version to `terraform destroy` still fails on Tachyon.**

## [0.2.0] - 2026-09-29
### Changed
- Move non-current object versions above 512 KiB to Glacier Instant Retrieval as soon as they become
  non-current, and keep non-current versions for 90 days instead of 400 by default
  (`bucket_automatic_cleanup_days`). Until now they kept the class they had while current -
  Intelligent-Tiering, or Standard if overwritten before the day-0 transition ran. Smaller versions
  stay where they are, since the per-object transition fee outweighs the saving;
  `bucket_noncurrent_version_transition_min_size` sets the threshold. **Applying this expires every
  non-current version older than 90 days on an existing bucket; set
  `bucket_automatic_cleanup_days = 400` to keep the previous retention.**

## [0.1.16] - 2026-09-22
### Changed
- Update the Tachyon Lambda@Edge package to `r53`.

## [0.1.15] - 2026-09-18
### Changed
- Answer plain HTTP viewer requests with a redirect to HTTPS instead of serving them, on every cache
  behavior. `viewer_protocol_policy` had been `allow-all` since the module's first version - the AWS
  console default of the time, carried forward rather than chosen. Purple never issues HTTP URLs, so
  nothing of ours was being served that way: a request arriving over HTTP comes from a third party, an
  old hardcoded link, or an absolute `http://` asset URL inside older content. Those keep working
  through the 301 at the cost of one extra round trip, while a signed URL requested over HTTP no
  longer travels in cleartext with its signature attached, replayable until it expires.
  The new `cloudfront_viewer_protocol_policy` variable sets this per distribution: `https-only`
  answers HTTP with 403 rather than redirecting, and `allow-all` restores the previous behavior for a
  legacy client that turns out not to follow the redirect. **Applying this triggers a CloudFront
  distribution deployment, which takes a few minutes to propagate; cached objects are unaffected.**

## [0.1.14] - 2026-09-18
### Added
- `cloudfront_additional_public_key_ids`, a list of existing CloudFront public key IDs to trust
  alongside the key this module creates. They are appended to the module's key group, so every cache
  behavior that requires signed URLs accepts them. The keys stay unmanaged - only their IDs are
  referenced - so a key that other distributions depend on is never owned by this module's state.
  This exists for adopting the module on a distribution that already serves signed URLs. CloudFront
  verifies a signed URL by looking up the `Key-Pair-Id` it carries among the keys in the key groups
  attached to the behavior, so the key this module creates is a different key even when its material
  is byte-identical to the one already in use. Without the existing ID in this list, the trust set
  changes the moment the distribution deploys and every URL signed with the old key is rejected until
  whoever issues those URLs has been switched over - an outage for the duration of the cutover.
  Listing the existing ID keeps both keys valid, which separates the apply from the key migration and
  leaves the latter reversible. CloudFront allows 5 public keys per key group and the module already
  uses two, so at most three IDs fit. **With the default `[]` this is a no-op: the key group keeps
  exactly the members it had, so upgrading on its own does not touch the distribution.**

## [0.1.13] - 2026-09-17
### Changed
- Drop `Origin`, `Access-Control-Request-Method`, `Access-Control-Request-Headers` and `Referer` from the
  CloudFront cache key; the headers policy is now `none`. All four remain in the origin request policy, so
  S3 and the Tachyon Lambda@Edge still receive them unchanged - only the cache key drops them.
  None of the four can change the cached object: CORS is answered at the edge by the response headers
  policy, which derives `Access-Control-Allow-Origin` from the viewer's `Origin` on every response it
  serves, cache hits included; the two `Access-Control-Request-*` headers are sent only on a preflight
  `OPTIONS`, which is never cached because it is not in `cached_methods`; and `Referer` has no consumer at
  all - Tachyon keys solely on the request path and the image query parameters. Keying on them multiplied
  the entries per object by the product of their distinct values, so how much hit rate this recovers
  depends on a distribution's traffic mix - most on the small, frequently requested objects, and most of
  all where a web experience is served from the same host as its assets and `Referer` carries a full page
  URL. **Applying this updates the cache policy in place - its id does not change, so attached
  distributions are not replaced - and triggers a CloudFront distribution deployment; cached objects are
  re-keyed, so expect a brief dip in hit rate before it settles.**

## [0.1.12] - 2026-09-04
### Changed
- Update the Tachyon Lambda@Edge package to `r51`.

## [0.1.11] - 2026-09-02
### Changed
- Update the Tachyon Lambda@Edge package to `r48`.

## [0.1.10] - 2026-08-21
### Changed
- Keep the attribution query parameters `appId` and `platform` out of the CloudFront cache key and out of the
  origin request policy. They exist only to attribute traffic in access-log analysis: neither changes the object
  returned - the request path is the S3 key - and CloudFront records the query string verbatim in the access log
  whether or not it is part of the cache key. Keying on them split the cache across values that all resolve to
  the same object, which cost hit rate on exactly the small, frequently requested objects where it matters most.
  The exclusion is unconditional and no longer tied to `cloudfront_exclude_tracking_params`, which now covers
  only third-party click-tracking parameters. As a result `query_string_behavior` is always `allExcept`, where
  it was `all` for callers that left that variable at its default. Parameters that do change the response -
  `response-content-disposition` and the Tachyon image parameters `w`/`h`/`webp`/`quality`/`crop` - stay in the
  cache key. **Applying this updates the cache and origin request policies in place - their ids do not change,
  so attached distributions are not replaced - and triggers a CloudFront distribution deployment; cached objects
  are re-keyed, so expect a brief dip in hit rate before it settles above the previous level.**

## [0.1.9] - 2026-08-10
### Changed
- Raise the default Tachyon memory from 512 MB to 2048 MB, and expose it as `tachyon_memory_size`.
  512 MB is not enough for larger source images: decoding an original into a bitmap needs far more memory than
  the encoded file size suggests, and on exceeding its allocation Lambda kills the function rather than letting
  it return an error. Because Tachyon runs as an origin-request Lambda@Edge, CloudFront has by then accepted
  the viewer connection and has nothing to send, so callers see a connected but silent socket until the 30s
  timeout expires rather than a failure they can act on.
  Lambda CPU scales with memory, so this also cuts resize duration; for CPU-bound work the billed GB-ms should
  stay roughly flat. **Applying this republishes the Lambda@Edge version and triggers a CloudFront
  distribution deployment, which takes a few minutes to propagate.**

## [0.1.8] - 2026-08-06
### Changed
- Grant the CloudFront service principal `s3:ListBucket` on the bucket, so a request for an
  object that does not exist returns `404` instead of `403`. Previously a missing object and a
  rejected signature were indistinguishable to both viewers and log analysis.

## [0.1.7] - 2026-03-05
### Fixed
- Correct default value for `cloudfront_logging_config`.
- Correct default values for `viewer_certificate`.

## [0.1.6] - 2026-03-05
### Fixed
- Use the correct region for `cookies_private_key`.

## [0.1.5] - 2026-03-05
### Changed
- Reverted "Re-add configuration_aliases for migrations" (0.1.1) and "Re-add providers for migrations" (0.1.2).

## [0.1.4] - 2026-03-05
### Changed
- Disable `origin_access_control`.

## [0.1.3] - 2026-03-05
### Fixed
- Fix origin custom headers.

## [0.1.2] - 2026-03-05
### Added
- Re-add providers to support migrations.

## [0.1.1] - 2026-03-05
### Added
- Re-add `configuration_aliases` to support migrations.

## [0.1.0] - 2026-03-05
### Changed
- Switch to the `region` parameter for the AWS provider (aligns with newer AWS provider configuration).

## [0.0.61] - 2026-02-23
### Added
- New `cloudfront_distribution_arn` output.

## [0.0.60] - 2025-10-02
### Changed
- Make CloudFront tracking-parameter exclusion optional.

## [0.0.59] - 2025-10-02
### Added
- Add CloudFront cache and origin request policy.

## [0.0.58] - 2025-08-22
### Changed
- Update Lambda runtime to Node.js 22.x (#1).

## [0.0.57] - 2025-04-23
### Changed
- Update modules and providers.

## [0.0.56] - 2025-03-12
### Added
- Add thumbnails path from root.

## [0.0.55] - 2025-02-20
### Added
- New `s3_access_policy_arn` output.

## [0.0.54] - 2025-02-20
### Fixed
- Fix newlines problem.

## [0.0.53] - 2025-02-20
### Fixed
- Attempt to fix newlines problem.

## [0.0.52] - 2025-02-18
### Fixed
- Fix `bucket_prefix` variable.

## [0.0.51] - 2025-02-18
### Added
- New `bucket_prefix` variable.

## [0.0.50] - 2025-01-31
### Added
- Add cleanup of deletion markers to the lifecycle policy.

## [0.0.49] - 2025-01-31
### Added
- Add automatic cleanup lifecycle policy.

## [0.0.48] - 2025-01-06
### Changed
- Upgrade Tachyon.

## [0.0.47] - 2025-01-06
### Changed
- Upgrade Tachyon.

## [0.0.46] - 2024-11-04
### Changed
- Upgrade Tachyon.

## [0.0.45] - 2024-10-17
### Added
- Add support for `logging_config`.

## [0.0.44] - 2024-09-23
### Added
- Add support for new web paths.

## [0.0.43] - 2024-07-02
### Changed
- Pin module versions and update parameters.

## [0.0.42] - 2024-02-23
### Added
- Enable `INTELLIGENT_TIERING` lifecycle rule.

## [0.0.41] - 2023-12-14
### Changed
- Update bucket object ownership configuration.

## [0.0.40] - 2023-08-04
### Changed
- Adjust CORS policy.

## [v0.0.39] - 2023-04-27
### Fixed
- Fix defaults for the bucket.

## [v0.0.38] - 2023-03-20
### Added
- Add variable for public web access.

## [v0.0.37] - 2023-03-20
### Changed
- Extract CloudFront and Lambdas into separate sub-modules.
- Reverted "Allow public access to web resources" (0.0.36).

## [v0.0.36] - 2023-03-18
### Changed
- Allow public access to web resources.

## [v0.0.35] - 2023-03-17
### Changed
- Set CloudFront cookie `SameSite` to `None`.

## [v0.0.34] - 2023-03-17
### Fixed
- Fix CORS configuration for CloudFront.

## [v0.0.33] - 2023-03-02
### Added
- Add public TTS path.

## [v0.0.31] - [v0.0.32] - 2023-02-21
### Changed
- Switch to a prepackaged Lambda source.

## [v0.0.26] - [v0.0.30] - 2023-02-20
### Added
- Add Lambda for adding signed cookies (v0.0.26), with subsequent Lambda configuration updates.

## [v0.0.25] - 2023-02-18
### Changed
- Revert "Add additional behaviours for web access" (v0.0.23 / v0.0.24).

## [v0.0.23] - [v0.0.24] - 2023-02-16
### Added
- Add additional behaviours for web access.

## [v0.0.22] - 2022-10-27
### Changed
- Disable HTTP/3 (QUIC) due to issues with Apple iOS clients.
- Add IntelliJ IDEA configuration folder to `.gitignore`.

## [v0.0.21] - 2022-10-13
### Added
- Add permissions to use Polly.

## [v0.0.20] - 2022-10-13
### Changed
- Adjust default comment for CloudFront.

## [v0.0.19] - 2022-10-13
### Fixed
- Fix IAM user default naming.

## [v0.0.18] - 2022-10-13
### Changed
- Disable Brotli compression.

## [v0.0.17] - 2022-09-28
### Removed
- Remove empty `security_headers_config` block.

## [v0.0.16] - 2022-09-27
### Changed
- Enable compression in the CloudFront configuration.

## [v0.0.15] - 2022-09-27
### Changed
- Change CloudFront policy names.

## [v0.0.14] - 2022-09-27
### Changed
- Switch to Origin Access Control policy for the S3 origin.

## [v0.0.13] - 2022-09-27
### Changed
- Switch to the regional domain name for the S3 bucket origin.

## [v0.0.12] - 2022-09-27
### Changed
- Create the new signing key before destroying the old one.

## [v0.0.11] - 2022-09-27
### Changed
- Adjust the names of the public key and key group.

## [v0.0.9] - [v0.0.10] - 2022-09-27
### Changed
- Switch to using a public key in a key group for CloudFront signing.

## [v0.0.8] - 2022-09-26
### Added
- Add configurable CORS response policy.

## [v0.0.7] - 2022-09-26
### Changed
- Update minimum requirement for the AWS provider.

## [v0.0.6] - 2022-09-26
### Changed
- Change source of the ACM module.

## [v0.0.5] - 2022-09-26
### Fixed
- Fix optional CloudFront domain.

## [v0.0.4] - 2022-09-23
### Changed
- Publish new versions of the Lambda.

## [v0.0.3] - 2022-09-23
### Fixed
- Fix Tachyon permissions for the bucket and Cloudflare caching policy.

## [v0.0.2] - 2022-09-23
### Changed
- Update README.

## [v0.0.1] - 2022-09-23
### Added
- Initial version.

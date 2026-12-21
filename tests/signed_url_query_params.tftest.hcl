# catalog-api redirects to CloudFront signed URLs (Expires, Signature, Key-Pair-Id, or Policy for a
# custom policy). On a behaviour with a trusted key group CloudFront checks them and drops them
# before it goes to the origin. On an unsigned behaviour (public/*, tts/*, thumbnails,
# public_key_prefixes, the web package paths with cloudfront_public_web) they are ordinary query
# strings: forwarded to S3, which reads Signature as a second authentication next to the origin
# access control's SigV4 and answers 400 "Only one auth mechanism allowed" (BACKEND-11031). So
# neither policy may forward them; query strings in the cache key reach the origin whatever the
# origin request policy says, so both lists need them.

mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{}"
    }
  }

  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }
}

override_module {
  target = module.lambdas
  outputs = {
    tachyon_qualified_arn = "arn:aws:lambda:us-east-1:123456789012:function:tachyon:1"
  }
}

variables {
  bucket_name = "purple-files-test"
}

run "signed_url_params_never_reach_the_origin" {
  command = plan

  assert {
    condition = alltrue([
      for param in ["Expires", "Signature", "Key-Pair-Id", "Policy"] :
      contains(aws_cloudfront_cache_policy.s3.parameters_in_cache_key_and_forwarded_to_origin[0].query_strings_config[0].query_strings[0].items, param)
    ])
    error_message = "The cache policy must leave the signed-URL parameters out of the cache key, which is forwarded to the origin"
  }

  assert {
    condition = alltrue([
      for param in ["Expires", "Signature", "Key-Pair-Id", "Policy"] :
      contains(aws_cloudfront_origin_request_policy.s3.query_strings_config[0].query_strings[0].items, param)
    ])
    error_message = "The origin request policy must not forward the signed-URL parameters to S3"
  }
}

run "response_changing_params_still_reach_the_origin" {
  command = plan

  assert {
    condition = !anytrue([
      for param in ["response-content-disposition", "w", "h", "webp", "quality", "crop"] :
      contains(aws_cloudfront_origin_request_policy.s3.query_strings_config[0].query_strings[0].items, param)
    ])
    error_message = "response-content-disposition and the Tachyon image parameters change the response and must stay forwarded"
  }

  assert {
    condition = !anytrue([
      for param in ["response-content-disposition", "w", "h", "webp", "quality", "crop"] :
      contains(aws_cloudfront_cache_policy.s3.parameters_in_cache_key_and_forwarded_to_origin[0].query_strings_config[0].query_strings[0].items, param)
    ])
    error_message = "response-content-disposition and the Tachyon image parameters change the response and must stay in the cache key"
  }
}

run "tts_stays_unsigned" {
  command = plan

  assert {
    condition     = contains(output.cloudfront_unsigned_path_patterns, "tts/*")
    error_message = "tts/* keeps serving legacy TTS without a signed URL"
  }
}

output "bucket" {
  value = aws_s3_bucket.photos.id
}

output "lambda_function" {
  value = aws_lambda_function.photo_processor.function_name
}

output "api_role_arn" {
  value = aws_iam_role.api.arn
}

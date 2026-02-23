# aws-vdi/lambda/lambda.tf -- Terraform config for auto-shutdown Lambda
#
# Deploy this separately after the main VDI infrastructure is running.
# Lambda checks CPU utilization and stops idle instances.
#
# Usage:
#   cd lambda
#   terraform init
#   terraform apply -var="idle_threshold_minutes=120"
#
# See: auto_shutdown.py, ../main.tf

terraform {
  required_version = ">= 1.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.0"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project = "the_vm_garage"
    }
  }
}

# ------------------------------------------------------------------
# Variables
# ------------------------------------------------------------------

variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "idle_threshold_minutes" {
  description = "Minutes of idle time before auto-shutdown"
  type        = number
  default     = 120
}

variable "lambda_schedule" {
  description = "EventBridge schedule expression (e.g., rate(30 minutes))"
  type        = string
  default     = "rate(30 minutes)"
}

# ------------------------------------------------------------------
# Lambda Package
# ------------------------------------------------------------------

data "archive_file" "lambda_zip" {
  type        = "zip"
  source_file = "${path.module}/auto_shutdown.py"
  output_path = "${path.module}/auto_shutdown.zip"
}

# ------------------------------------------------------------------
# IAM Role for Lambda
# ------------------------------------------------------------------

resource "aws_iam_role" "lambda_role" {
  name_prefix = "vdi-auto-shutdown-"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
      }
    ]
  })

  tags = {
    Name    = "vdi-auto-shutdown-role"
    Project = "the_vm_garage"
  }
}

resource "aws_iam_role_policy" "lambda_policy" {
  name_prefix = "vdi-auto-shutdown-"
  role        = aws_iam_role.lambda_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "ec2:DescribeInstances",
          "ec2:StopInstances",
          "cloudwatch:GetMetricStatistics",
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "*"
      }
    ]
  })
}

# ------------------------------------------------------------------
# Lambda Function
# ------------------------------------------------------------------

resource "aws_lambda_function" "auto_shutdown" {
  filename         = data.archive_file.lambda_zip.output_path
  function_name    = "vdi-auto-shutdown"
  role             = aws_iam_role.lambda_role.arn
  handler          = "auto_shutdown.lambda_handler"
  source_code_hash = data.archive_file.lambda_zip.output_base64sha256
  runtime          = "python3.11"
  timeout          = 60

  environment {
    variables = {
      IDLE_THRESHOLD_MINUTES = var.idle_threshold_minutes
    }
  }

  tags = {
    Name    = "vdi-auto-shutdown"
    Project = "the_vm_garage"
  }
}

# ------------------------------------------------------------------
# CloudWatch Logs
# ------------------------------------------------------------------

resource "aws_cloudwatch_log_group" "lambda_logs" {
  name              = "/aws/lambda/${aws_lambda_function.auto_shutdown.function_name}"
  retention_in_days = 7

  tags = {
    Name    = "vdi-auto-shutdown-logs"
    Project = "the_vm_garage"
  }
}

# ------------------------------------------------------------------
# EventBridge Trigger
# ------------------------------------------------------------------

resource "aws_cloudwatch_event_rule" "schedule" {
  name_prefix         = "vdi-auto-shutdown-"
  description         = "Trigger VDI auto-shutdown Lambda"
  schedule_expression = var.lambda_schedule

  tags = {
    Name    = "vdi-auto-shutdown-schedule"
    Project = "the_vm_garage"
  }
}

resource "aws_cloudwatch_event_target" "lambda" {
  rule      = aws_cloudwatch_event_rule.schedule.name
  target_id = "vdi-auto-shutdown-lambda"
  arn       = aws_lambda_function.auto_shutdown.arn
}

resource "aws_lambda_permission" "allow_eventbridge" {
  statement_id  = "AllowExecutionFromEventBridge"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.auto_shutdown.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.schedule.arn
}

# ------------------------------------------------------------------
# Outputs
# ------------------------------------------------------------------

output "lambda_function_name" {
  description = "Lambda function name"
  value       = aws_lambda_function.auto_shutdown.function_name
}

output "lambda_function_arn" {
  description = "Lambda function ARN"
  value       = aws_lambda_function.auto_shutdown.arn
}

output "schedule" {
  description = "EventBridge schedule"
  value       = aws_cloudwatch_event_rule.schedule.schedule_expression
}

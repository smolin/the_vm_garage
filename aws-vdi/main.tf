# aws-vdi/main.tf -- Terraform config for ephemeral VDI instances
#
# Creates an EC2 instance with configurable provision modules.
# Architecture (x86_64 vs arm64) and module list are configurable.
#
# Usage:
#   terraform init
#   terraform plan -var="vdi_name=zscaler-vdi" -var="modules=[\"base\",\"devops-tools\",\"desktop\",\"zscaler\"]"
#   terraform apply
#
# See: ../README_vdi_option.md, ../provision/

terraform {
  required_version = ">= 1.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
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
  description = "AWS region for VDI instance"
  type        = string
  default     = "us-east-1"
}

variable "vdi_name" {
  description = "Name for the VDI instance"
  type        = string
  default     = "generic-vdi"
}

variable "instance_type" {
  description = "EC2 instance type"
  type        = string
  default     = "t3.medium"
}

variable "architecture" {
  description = "Architecture: amd64 or arm64"
  type        = string
  default     = "amd64"

  validation {
    condition     = contains(["amd64", "arm64"], var.architecture)
    error_message = "Architecture must be amd64 or arm64"
  }
}

variable "modules" {
  description = "List of provision modules to run (e.g. [\"base\", \"desktop\", \"zscaler\"])"
  type        = list(string)
  default     = ["base", "devops-tools", "desktop"]
}

variable "use_spot" {
  description = "Use spot instances (70% savings, may be interrupted)"
  type        = bool
  default     = true
}

variable "spot_max_price" {
  description = "Max spot price (set slightly above on-demand price)"
  type        = string
  default     = "0.05"
}

variable "root_volume_size" {
  description = "Root EBS volume size in GB"
  type        = number
  default     = 30
}

variable "ssh_public_key_path" {
  description = "Path to SSH public key for instance access"
  type        = string
  default     = "~/.ssh/the_vm_garage.pub"
}

variable "allowed_cidr_blocks" {
  description = "CIDR blocks allowed to access SSH and VNC (use your home IP/32)"
  type        = list(string)
  default     = ["0.0.0.0/0"] # WARNING: Change this to your IP
}

variable "s3_bucket_name" {
  description = "S3 bucket name for provision scripts"
  type        = string
}

variable "enable_vnc" {
  description = "Enable VNC port (requires desktop module)"
  type        = bool
  default     = true
}

variable "auto_shutdown_enabled" {
  description = "Enable auto-shutdown Lambda function"
  type        = bool
  default     = true
}

variable "idle_threshold_minutes" {
  description = "Minutes of idle time before auto-shutdown"
  type        = number
  default     = 120
}

# ------------------------------------------------------------------
# Data Sources
# ------------------------------------------------------------------

# Get latest Debian 12 AMI for specified architecture
data "aws_ami" "debian12" {
  most_recent = true
  owners      = ["136693071363"] # Debian official

  filter {
    name   = "name"
    values = ["debian-12-${var.architecture == "amd64" ? "amd64" : "arm64"}-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# ------------------------------------------------------------------
# Networking
# ------------------------------------------------------------------

resource "aws_security_group" "vdi" {
  name_prefix = "${var.vdi_name}-"
  description = "Security group for ${var.vdi_name} VDI instance"

  ingress {
    description = "SSH access"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = var.allowed_cidr_blocks
  }

  dynamic "ingress" {
    for_each = var.enable_vnc ? [1] : []
    content {
      description = "VNC access"
      from_port   = 5901
      to_port     = 5901
      protocol    = "tcp"
      cidr_blocks = var.allowed_cidr_blocks
    }
  }

  egress {
    description = "Allow all outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name    = "${var.vdi_name}-sg"
    Project = "the_vm_garage"
  }
}

# ------------------------------------------------------------------
# IAM Role for EC2 (to access S3 provision scripts)
# ------------------------------------------------------------------

resource "aws_iam_role" "vdi_role" {
  name_prefix = "${var.vdi_name}-"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
      }
    ]
  })

  tags = {
    Name    = "${var.vdi_name}-role"
    Project = "the_vm_garage"
  }
}

resource "aws_iam_role_policy" "vdi_s3_access" {
  name_prefix = "${var.vdi_name}-s3-"
  role        = aws_iam_role.vdi_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:ListBucket"
        ]
        Resource = [
          "arn:aws:s3:::${var.s3_bucket_name}",
          "arn:aws:s3:::${var.s3_bucket_name}/*"
        ]
      }
    ]
  })
}

resource "aws_iam_instance_profile" "vdi_profile" {
  name_prefix = "${var.vdi_name}-"
  role        = aws_iam_role.vdi_role.name

  tags = {
    Name    = "${var.vdi_name}-profile"
    Project = "the_vm_garage"
  }
}

# ------------------------------------------------------------------
# SSH Key Pair
# ------------------------------------------------------------------

resource "aws_key_pair" "vdi" {
  key_name_prefix = "${var.vdi_name}-"
  public_key      = file(pathexpand(var.ssh_public_key_path))

  tags = {
    Name    = "${var.vdi_name}-key"
    Project = "the_vm_garage"
  }
}

# ------------------------------------------------------------------
# EC2 Instance
# ------------------------------------------------------------------

resource "aws_instance" "vdi" {
  ami                    = data.aws_ami.debian12.id
  instance_type          = var.instance_type
  key_name               = aws_key_pair.vdi.key_name
  vpc_security_group_ids = [aws_security_group.vdi.id]
  iam_instance_profile   = aws_iam_instance_profile.vdi_profile.name

  # Spot instance configuration
  dynamic "instance_market_options" {
    for_each = var.use_spot ? [1] : []
    content {
      market_type = "spot"
      spot_options {
        max_price                      = var.spot_max_price
        spot_instance_type             = "persistent"
        instance_interruption_behavior = "stop"
      }
    }
  }

  root_block_device {
    volume_size           = var.root_volume_size
    volume_type           = "gp3"
    delete_on_termination = false
    encrypted             = true

    tags = {
      Name    = "${var.vdi_name}-root"
      Project = "the_vm_garage"
    }
  }

  user_data = templatefile("${path.module}/cloud-init.yml.tftpl", {
    s3_bucket = var.s3_bucket_name
    modules   = var.modules
  })

  tags = {
    Name         = var.vdi_name
    AutoShutdown = var.auto_shutdown_enabled ? "true" : "false"
    Project      = "the_vm_garage"
  }

  # Start stopped by default to save costs
  lifecycle {
    ignore_changes = [ami]
  }
}

# ------------------------------------------------------------------
# Outputs
# ------------------------------------------------------------------

output "instance_id" {
  description = "EC2 instance ID"
  value       = aws_instance.vdi.id
}

output "instance_public_ip" {
  description = "Public IP address"
  value       = aws_instance.vdi.public_ip
}

output "ssh_command" {
  description = "SSH command to connect"
  value       = "ssh -i ${replace(pathexpand(var.ssh_public_key_path), ".pub", "")} admin@${aws_instance.vdi.public_ip}"
}

output "vnc_url" {
  description = "VNC connection URL"
  value       = var.enable_vnc ? "vnc://${aws_instance.vdi.public_ip}:5901" : "VNC not enabled"
}

output "s3_bucket_name" {
  description = "S3 bucket for provision scripts"
  value       = var.s3_bucket_name
}

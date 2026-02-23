#!/usr/bin/env bash
# aws-vdi/setup-s3.sh -- create S3 bucket and upload provision scripts
#
# Creates a private S3 bucket and uploads all provision scripts.
# Bucket name must be globally unique.
#
# Usage:
#   ./setup-s3.sh <bucket-name>
#
# See: main.tf, cloud-init.yml.tftpl, ../provision/

set -euo pipefail

# ------------------------------------------------------------------
# Validation
# ------------------------------------------------------------------

if [[ $# -ne 1 ]]; then
    echo "Usage: $0 <bucket-name> (default: the-vm-garage)"
    echo "Example: $0 my-vdi-provision-scripts"
    exit 1
fi

BUCKET_NAME="$1"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# ------------------------------------------------------------------
# Create S3 bucket
# ------------------------------------------------------------------

echo "INFO: Creating S3 bucket ${BUCKET_NAME}..."

if aws s3 ls "s3://${BUCKET_NAME}" 2>/dev/null; then
    echo "INFO: Bucket ${BUCKET_NAME} already exists, skipping creation"
else
    aws s3 mb "s3://${BUCKET_NAME}"
    
    # Block public access
    aws s3api put-public-access-block \
        --bucket "${BUCKET_NAME}" \
        --public-access-block-configuration \
        "BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true"
    
    echo "INFO: Bucket created with public access blocked"
fi

# ------------------------------------------------------------------
# Upload provision scripts
# ------------------------------------------------------------------

echo "INFO: Uploading provision scripts from ${ROOT}/provision/ ..."

aws s3 sync "${ROOT}/provision/" "s3://${BUCKET_NAME}/provision/" \
    --exclude "*" \
    --include "*.sh" \
    --delete

echo "INFO: Upload complete"

# ------------------------------------------------------------------
# List uploaded files
# ------------------------------------------------------------------

echo "INFO: Files in bucket:"
aws s3 ls "s3://${BUCKET_NAME}/provision/"

echo ""
echo "INFO: S3 setup complete"
echo "INFO: Use this bucket name in Terraform: -var=\"s3_bucket_name=${BUCKET_NAME}\""

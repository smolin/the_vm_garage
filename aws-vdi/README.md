# aws-vdi -- Ephemeral VDI on AWS EC2

Terraform infrastructure for running ephemeral VDI instances on native x86_64 or
arm64 AWS EC2 hardware.  Reuses the same provision modules from the local QEMU
setup.  Designed for cost-optimized spot instances that start/stop on demand.

See: ../README.md, ../README_vdi_option.md, ../provision/

---

## Quick Start

    aws sso login # user smolin
    ./aws-vdi.sh start
    ./aws-vdi.sh vnc



## Setup

### 1. Prerequisites

- Terraform >= 1.0
- AWS CLI configured with credentials
- SSH key pair at `~/.ssh/the_vm_garage.pub` (or customize path)

### 2. Create S3 bucket and upload provision scripts

```bash
# From this directory
./setup-s3.sh the-vm-garage

# Note the bucket name for next step
```

### 3. Deploy VDI infrastructure

```bash
# Initialize Terraform
terraform init

# Plan with your configuration
terraform plan \
  -var="vdi_name=zscaler-vdi" \
  -var="s3_bucket_name=the-vm-garage" \
  -var="architecture=amd64" \
  -var="modules=[\"base\",\"devops-tools\",\"desktop\",\"zscaler\"]" \
  -var="allowed_cidr_blocks=[\"50.38.40.247/32\"]"

# Apply (creates instance in running state, and on first run it provisions)
terraform apply
```

On first run, the provision script runs. Check status:

    $(terraform output ssh_command) "cloud-init status"

Pay attention to AWS_REGION, currently us-east-1



### 4. Use the VDI

```bash
# Start and connect
./aws-vdi.sh start          # Starts instance, waits for SSH, prints VNC URL
./aws-vdi.sh vnc            # Get VNC connection string
./aws-vdi.sh ssh            # SSH into instance

# Stop when done
./aws-vdi.sh stop           # Or let Lambda auto-shutdown after 2h idle
```



---

## Configuration Variables

### Required Variables

| Variable | Description | Example |
|----------|-------------|---------|
| `s3_bucket_name` | S3 bucket with provision scripts | `"my-vdi-provision-scripts"` |

### Key Optional Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `vdi_name` | `"generic-vdi"` | Instance name |
| `aws_region` | `"us-east-1"` | AWS region |
| `architecture` | `"amd64"` | CPU arch: `amd64` or `arm64` |
| `modules` | `["base","devops-tools","desktop"]` | Provision modules to run |
| `instance_type` | `"t3.medium"` | EC2 instance type |
| `use_spot` | `true` | Use spot instances (70% savings) |
| `root_volume_size` | `30` | EBS volume size (GB) |
| `allowed_cidr_blocks` | `["0.0.0.0/0"]` | IPs allowed to SSH/VNC |
| `enable_vnc` | `true` | Open VNC port 5901 |
| `auto_shutdown_enabled` | `true` | Tag for Lambda auto-shutdown |

See `main.tf` for complete variable list.



---

## Example Configurations

### Zscaler VDI (x86_64, full stack)

```bash
terraform apply \
  -var="vdi_name=zscaler-vdi" \
  -var="s3_bucket_name=my-vdi-provision-scripts" \
  -var="architecture=amd64" \
  -var="modules=[\"base\",\"devops-tools\",\"desktop\",\"zscaler\"]" \
  -var="allowed_cidr_blocks=[\"203.0.113.42/32\"]"
```

Note: start the zscaler GUI with `/opt/zscaler/bin/ZSTray`

### Lightweight DevOps Console (ARM64, no desktop)

```bash
terraform apply \
  -var="vdi_name=devops-console" \
  -var="s3_bucket_name=my-vdi-provision-scripts" \
  -var="architecture=arm64" \
  -var="instance_type=t4g.small" \
  -var="modules=[\"base\",\"devops-tools\"]" \
  -var="enable_vnc=false" \
  -var="allowed_cidr_blocks=[\"203.0.113.42/32\"]"
```

### Desktop Testing Environment (on-demand instead of spot)

```bash
terraform apply \
  -var="vdi_name=desktop-test" \
  -var="s3_bucket_name=my-vdi-provision-scripts" \
  -var="use_spot=false" \
  -var="modules=[\"base\",\"desktop\"]"
```



---

## Auto-Shutdown Lambda (Optional)

Deploy a Lambda function to automatically stop idle instances after 2 hours of
low CPU usage.  This prevents forgotten instances from racking up costs.

```bash
cd lambda
terraform init

# Deploy with default settings (check every 30min, stop after 2h idle)
terraform apply

# Or customize
terraform apply \
  -var="idle_threshold_minutes=180" \
  -var="lambda_schedule=rate(15 minutes)"
```

The Lambda checks CPU utilization for all running instances tagged with
`AutoShutdown=true` (set by main.tf when `auto_shutdown_enabled=true`).



---

## CLI Wrapper (aws-vdi.sh)

Simple wrapper around AWS CLI for daily operations:

```bash
./aws-vdi.sh start      # Start instance, wait for SSH, print connection info
./aws-vdi.sh stop       # Stop instance
./aws-vdi.sh status     # Show state and public IP
./aws-vdi.sh ssh        # SSH into instance
./aws-vdi.sh vnc        # Print VNC URL
./aws-vdi.sh info       # Show full instance details (JSON)
```

The script reads the instance ID from `terraform.tfstate` automatically.



---

## Cost Estimate

Spot instance, 4 hours/day, 20 days/month:

| Component | Cost |
|-----------|------|
| EC2 t3.medium spot (80h) | ~$1.00 |
| EBS gp3 30GB (always-on) | ~$3.00 |
| Data transfer out (10GB) | ~$0.90 |
| **Total** | **~$5/month** |

On-demand instances are ~3x more expensive (~$3.33 for 80 hours = ~$2.66 + storage).



---

## Architecture

- **Base**: Debian 12 cloud image (official Debian AMI)
- **Provisioning**: Cloud-init downloads provision scripts from S3 and runs them
  in sequence on first boot
- **Networking**: Default VPC, public IP, security group locks SSH/VNC to your IP
- **Storage**: EBS gp3 root volume with `delete_on_termination=false` to persist
  across stop/start cycles
- **IAM**: Instance profile with S3 read access to provision script bucket
- **Spot**: Persistent spot instances with `instance_interruption_behavior=stop`
  automatically resume when capacity is available



---

## Workflow

### First Time Setup

1. `./setup-s3.sh <bucket-name>` - Creates S3 bucket, uploads provision scripts
2. `terraform init && terraform apply` - Creates infrastructure (instance starts stopped)
3. `./aws-vdi.sh start` - First boot runs cloud-init provisioning (~5-10 minutes)

### Daily Use

1. `./aws-vdi.sh start` - 2-3 minute boot + SSH ready
2. `./aws-vdi.sh vnc` - Get VNC URL, connect with VNC Viewer
3. Do work (Zscaler, browser, DevOps tools, etc.)
4. `./aws-vdi.sh stop` - Or let Lambda auto-stop after 2h idle

### Updates to Provision Scripts

1. Edit scripts in `../provision/`
2. `./setup-s3.sh <bucket-name>` - Re-uploads to S3
3. `terraform destroy && terraform apply` - Rebuild instance to re-run cloud-init
4. OR SSH in and manually run updated scripts



---

## Troubleshooting

### Cloud-init logs

SSH into instance and check:

```bash
sudo cat /var/log/cloud-init-output.log
```

### Provision script failures

Each module logs with `INFO:` and `ERROR:` prefixes.  Check cloud-init logs
for errors.

### Instance not starting

Check AWS Console for spot instance interruptions or capacity issues.

### VNC not connecting

- Verify security group allows your IP on port 5901
- Check desktop module ran successfully: `systemctl status vncserver-kilroy.service`
- VNC password is set in provision/desktop.sh (default: see script)



---

## Security Notes

- Lock `allowed_cidr_blocks` to your home IP (`x.x.x.x/32`) in production
- EBS volumes are encrypted by default
- S3 bucket has public access blocked
- Consider using AWS Systems Manager Session Manager instead of SSH (no open port 22)
- Zscaler credentials are never baked into AMI; enter manually via VNC tray



---

## Next Steps

- Add support for Elastic IPs (stable hostname across stop/start)
- Add Terraform remote state backend (S3 + DynamoDB)
- Create separate Terraform modules for reusability
- Add CloudWatch dashboard for cost tracking
- Investigate hibernation for sub-minute resume times

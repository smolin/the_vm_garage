# AWS VDI Option

This document outlines an ephemeral AWS-based VDI solution for running any
combination of provision modules on native EC2 hardware.  Originally designed
to address Zscaler TCG emulation performance issues on ARM64 Macs, but now
supports any module combination (base, devops-tools, desktop, zscaler).

See: README.md (Known Issues - Zscaler on ARM64 Macs), aws-vdi/README.md, provision/


## Problem Statement

Zscaler Client Connector only ships as x86_64 binaries.  On ARM64 hosts
(Apple Silicon Macs), QEMU falls back to TCG software emulation which is
10-100x slower than native virtualization.  This causes severe RCU stalls,
system hangs, and makes Zscaler unusable.

Solution: Run provision modules on native EC2 instances in AWS (x86_64 or arm64),
only spinning up when needed to minimize cost.  Supports any module combination
through configurable Terraform variables.


## Architecture Overview

Use plain EC2 with VNC instead of AWS WorkSpaces for simplicity and cost
control:

- Instance Type: t3.medium or t3a.medium (x86_64, 2 vCPU, 4GB RAM)
  - Burstable performance sufficient for Zscaler + browser work
  - ~$0.0416/hour on-demand ($30/month if always-on)
  - Spot instances: ~$0.0125/hour (~$9/month, 70% savings)

- AMI: Debian 12 x86_64 or Ubuntu 22.04 LTS
  - Reuse existing provision/ scripts with minimal changes
  - Cloud-init user-data runs base.sh, desktop.sh, zscaler.sh on first boot

- Storage: 30GB gp3 EBS root volume
  - ~$3/month storage cost when instance is stopped
  - Persists across stop/start cycles


## Cost Optimization: Hibernation vs Stop/Start

Option 1: Hibernation (Fastest resume, ~30 seconds)
- Saves RAM state to EBS, instant resume
- Cost while hibernated: EBS storage only (~$0.10/GB-month)
- 8GB instance = ~$0.80/month hibernated storage
- Resume time: ~30 seconds
- WARNING: Hibernation requires enabling on instance launch, uses more EBS space

Option 2: Stop/Start (Cheaper, slower resume ~2-3 minutes)
- Costs: EBS storage only (~$0.10/GB-month for gp3)
- 30GB root volume = ~$3/month
- Resume time: ~2-3 minutes (boot + Zscaler reconnect)
- Simpler, no special hibernation setup needed

Recommendation: Use Stop/Start unless you need sub-minute resume times
multiple times per day.


## Infrastructure as Code (Terraform)

```hcl
# aws-zscaler-vdi/main.tf
resource "aws_instance" "zscaler_vdi" {
  ami                    = "ami-xxxxxxxxx"  # Debian 12 x86_64
  instance_type          = "t3.medium"
  key_name               = aws_key_pair.vdi.key_name
  vpc_security_group_ids = [aws_security_group.vdi.id]
  
  # Use spot for 70% savings (with 2-minute interruption warning)
  instance_market_options {
    market_type = "spot"
    spot_options {
      max_price                      = "0.05"  # Bid slightly above on-demand
      spot_instance_type             = "persistent"
      instance_interruption_behavior = "stop"  # Auto-resume when capacity available
    }
  }
  
  root_block_device {
    volume_size           = 30
    volume_type           = "gp3"
    delete_on_termination = false  # Preserve data across stop/start
  }
  
  # Cloud-init provisions Zscaler on first boot
  user_data = file("${path.module}/cloud-init.yml")
  
  tags = {
    Name         = "zscaler-vdi"
    AutoShutdown = "true"  # For Lambda auto-shutdown
  }
}

resource "aws_security_group" "vdi" {
  name_prefix = "zscaler-vdi-"
  
  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["YOUR_HOME_IP/32"]  # Lock down SSH
  }
  
  ingress {
    from_port   = 5901
    to_port     = 5901
    protocol    = "tcp"
    cidr_blocks = ["YOUR_HOME_IP/32"]  # Lock down VNC
  }
  
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_key_pair" "vdi" {
  key_name   = "zscaler-vdi-key"
  public_key = file("~/.ssh/vdi-key.pub")
}

output "instance_id" {
  value = aws_instance.zscaler_vdi.id
}
```


## Cloud-Init User Data

Reuse existing provisioning scripts from this repo:

```yaml
#cloud-config
package_update: true
package_upgrade: true

write_files:
  - path: /root/.curlrc
    content: |
      ipv4
  - path: /etc/resolv.conf
    content: |
      nameserver 1.1.1.1
      nameserver 8.8.8.8

runcmd:
  # Disable systemd-resolved (like QEMU setup)
  - systemctl disable --now systemd-resolved
  
  # Download and run existing provision scripts
  # TODO: Upload provision/ to S3 and replace URLs below
  - curl -4 -o /tmp/base.sh https://YOUR_S3_BUCKET/provision/base.sh
  - curl -4 -o /tmp/desktop.sh https://YOUR_S3_BUCKET/provision/desktop.sh
  - curl -4 -o /tmp/zscaler.sh https://YOUR_S3_BUCKET/provision/zscaler.sh
  - bash /tmp/base.sh
  - bash /tmp/desktop.sh
  - bash /tmp/zscaler.sh
  
  # Start VNC on boot
  - systemctl enable --now vncserver@:1
```


## On-Demand Start/Stop Scripts

Local CLI wrapper for daily use:

```bash
#!/usr/bin/env bash
# aws-vdi.sh -- start/stop/status for AWS Zscaler VDI
#
# Usage:
#   ./aws-vdi.sh start     # Start instance, wait for ready, print VNC info
#   ./aws-vdi.sh stop      # Stop instance
#   ./aws-vdi.sh status    # Show running/stopped state + IP
#   ./aws-vdi.sh ssh       # SSH into instance
#   ./aws-vdi.sh vnc       # Print VNC connection string
#
# See: README.md, README_vdi_option.md, provision/zscaler.sh

set -euo pipefail

INSTANCE_ID="i-xxxxxxxxx"  # From Terraform output

case "${1:-}" in
  start)
    echo "INFO: Starting instance ${INSTANCE_ID}..."
    aws ec2 start-instances --instance-ids "${INSTANCE_ID}"
    aws ec2 wait instance-running --instance-ids "${INSTANCE_ID}"
    IP=$(aws ec2 describe-instances --instance-ids "${INSTANCE_ID}" \
      --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)
    echo "INFO: Instance running at ${IP}"
    echo "INFO: VNC: vnc://${IP}:5901"
    ;;
  
  stop)
    echo "INFO: Stopping instance ${INSTANCE_ID}..."
    aws ec2 stop-instances --instance-ids "${INSTANCE_ID}"
    ;;
  
  status)
    aws ec2 describe-instances --instance-ids "${INSTANCE_ID}" \
      --query 'Reservations[0].Instances[0].[State.Name,PublicIpAddress]' \
      --output table
    ;;
  
  ssh)
    IP=$(aws ec2 describe-instances --instance-ids "${INSTANCE_ID}" \
      --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)
    ssh -i ~/.ssh/vdi-key.pem admin@"${IP}"
    ;;
  
  vnc)
    IP=$(aws ec2 describe-instances --instance-ids "${INSTANCE_ID}" \
      --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)
    echo "vnc://${IP}:5901"
    ;;
  
  *)
    echo "Usage: $0 {start|stop|status|ssh|vnc}"
    exit 1
    ;;
esac
```


## Auto-Shutdown (Lambda + EventBridge)

Automatically stop the instance after 2 hours of inactivity to minimize cost:

```python
# lambda/auto_shutdown.py
# Lambda function to stop idle VDI instances
#
# Checks CPU utilization over last 2 hours; stops if avg < 5%.
# Schedule via EventBridge to run every 30 minutes.
#
# See: README_vdi_option.md

import boto3
import os
from datetime import datetime, timedelta

ec2 = boto3.client('ec2')
cloudwatch = boto3.client('cloudwatch')

INSTANCE_ID = os.environ['INSTANCE_ID']
IDLE_THRESHOLD_MINUTES = 120

def lambda_handler(event, context):
    # Check CPU utilization over last 2 hours
    response = cloudwatch.get_metric_statistics(
        Namespace='AWS/EC2',
        MetricName='CPUUtilization',
        Dimensions=[{'Name': 'InstanceId', 'Value': INSTANCE_ID}],
        StartTime=datetime.utcnow() - timedelta(minutes=IDLE_THRESHOLD_MINUTES),
        EndTime=datetime.utcnow(),
        Period=3600,  # 1 hour
        Statistics=['Average']
    )
    
    if not response['Datapoints'] or all(d['Average'] < 5 for d in response['Datapoints']):
        print(f"Instance {INSTANCE_ID} idle for {IDLE_THRESHOLD_MINUTES}m, stopping...")
        ec2.stop_instances(InstanceIds=[INSTANCE_ID])
    else:
        print(f"Instance {INSTANCE_ID} active, leaving running")
    
    return {'statusCode': 200}
```

Lambda IAM Policy:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "ec2:DescribeInstances",
        "ec2:StopInstances",
        "cloudwatch:GetMetricStatistics"
      ],
      "Resource": "*"
    }
  ]
}
```

EventBridge Rule: Schedule expression `rate(30 minutes)`


## Cost Estimate (Monthly)

Scenario: 4 hours/day, 20 days/month

| Component                      | Cost     |
|--------------------------------|----------|
| EC2 t3.medium spot (80 hours)  | ~$1.00   |
| EBS gp3 30GB (always-on)       | ~$3.00   |
| Data transfer out (10GB)       | ~$0.90   |
| Total                          | ~$5/month |

For comparison:
- AWS WorkSpaces (Windows): ~$25-35/month (always-on)
- Current local QEMU: Free but unusable due to TCG emulation


## Integration with Existing Workflow

1. Upload provision scripts to S3 (private bucket):

```bash
aws s3 mb s3://YOUR-BUCKET-NAME
aws s3 cp provision/ s3://YOUR-BUCKET-NAME/provision/ --recursive
```

2. Update cloud-init.yml with your S3 bucket URL

3. Terraform apply creates the instance (stopped by default)

4. Daily workflow:

```bash
./aws-vdi.sh start          # 2-3 minute wait
./aws-vdi.sh vnc            # Get VNC connection string
# ... do Zscaler work via VNC ...
./aws-vdi.sh stop           # Manual shutdown, or let Lambda auto-stop after 2h idle
```


## Security Considerations

- SSH/VNC access: Lock security group to your home IP only
- Instance credentials: Consider AWS Systems Manager Session Manager instead
  of SSH key (no open port 22)
- Zscaler credentials: Never bake into AMI; enter manually via VNC tray
- Elastic IP: Optional ($0.005/hour when stopped) for stable VNC hostname


## Alternative: AWS AppStream 2.0

If you want fully managed ephemeral VDI:
- ~$0.15/hour (3x more expensive than EC2)
- Built-in streaming protocol (no VNC)
- Automatic fleet scaling
- Better for multiple users or compliance requirements


## Implementation

A complete, generic AWS VDI implementation is available in `aws-vdi/`:

- `main.tf` - Terraform config with configurable architecture and module list
- `cloud-init.yml.tftpl` - Template that runs any module combination
- `setup-s3.sh` - Script to create S3 bucket and upload provision scripts
- `aws-vdi.sh` - CLI wrapper for start/stop/status/ssh/vnc
- `lambda/` - Auto-shutdown Lambda function (optional)
- `README.md` - Complete usage documentation

See `aws-vdi/README.md` for detailed setup and usage instructions.

## Next Steps

- Test end-to-end with Zscaler on x86_64
- Test with lightweight arm64 configurations (base + devops-tools only)
- Add Elastic IP support for stable hostnames
- Add Terraform remote state backend (S3 + DynamoDB)
- Investigate hibernation for sub-minute resume times

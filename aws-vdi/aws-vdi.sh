#!/usr/bin/env bash
# aws-vdi/aws-vdi.sh -- CLI wrapper for AWS VDI instance management
#
# Provides simple start/stop/status/connect commands for VDI instances.
# Instance ID is read from Terraform output.
#
# Usage:
#   ./aws-vdi.sh start     # Start instance, wait for ready, print connection info
#   ./aws-vdi.sh stop      # Stop instance
#   ./aws-vdi.sh status    # Show running/stopped state + IP
#   ./aws-vdi.sh ssh       # SSH into instance
#   ./aws-vdi.sh vnc       # Print VNC connection string
#   ./aws-vdi.sh info      # Show all instance details
#
# See: main.tf, ../README_vdi_option.md

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# ------------------------------------------------------------------
# Get instance ID from Terraform
# ------------------------------------------------------------------

get_instance_id() {
    if [[ ! -f "${SCRIPT_DIR}/terraform.tfstate" ]]; then
        echo "ERROR: terraform.tfstate not found. Run 'terraform apply' first."
        exit 1
    fi
    
    INSTANCE_ID=$(terraform -chdir="${SCRIPT_DIR}" output -raw instance_id 2>/dev/null)
    
    if [[ -z "${INSTANCE_ID}" ]]; then
        echo "ERROR: Could not read instance_id from Terraform output"
        exit 1
    fi
    
    echo "${INSTANCE_ID}"
}

# ------------------------------------------------------------------
# Get instance public IP
# ------------------------------------------------------------------

get_public_ip() {
    local INSTANCE_ID="$1"
    aws ec2 describe-instances --instance-ids "${INSTANCE_ID}" \
        --query 'Reservations[0].Instances[0].PublicIpAddress' \
        --output text
}

# ------------------------------------------------------------------
# Get instance state
# ------------------------------------------------------------------

get_state() {
    local INSTANCE_ID="$1"
    aws ec2 describe-instances --instance-ids "${INSTANCE_ID}" \
        --query 'Reservations[0].Instances[0].State.Name' \
        --output text
}

# ------------------------------------------------------------------
# Wait for SSH to be ready
# ------------------------------------------------------------------

wait_for_ssh() {
    local IP="$1"
    local MAX_ATTEMPTS=30
    local ATTEMPT=0
    
    echo "INFO: Waiting for SSH to be ready..."
    
    while [[ ${ATTEMPT} -lt ${MAX_ATTEMPTS} ]]; do
        if ssh -o ConnectTimeout=5 -o StrictHostKeyChecking=no "admin@${IP}" "exit" 2>/dev/null; then
            echo "INFO: SSH is ready"
            return 0
        fi
        ATTEMPT=$((ATTEMPT + 1))
        sleep 5
    done
    
    echo "WARNING: SSH not ready after ${MAX_ATTEMPTS} attempts"
    return 1
}

# ------------------------------------------------------------------
# Commands
# ------------------------------------------------------------------

case "${1:-}" in
    start)
        INSTANCE_ID=$(get_instance_id)
        echo "INFO: Starting instance ${INSTANCE_ID}..."
        
        STATE=$(get_state "${INSTANCE_ID}")
        if [[ "${STATE}" == "running" ]]; then
            echo "INFO: Instance is already running"
        else
            aws ec2 start-instances --instance-ids "${INSTANCE_ID}" >/dev/null
            echo "INFO: Waiting for instance to start..."
            aws ec2 wait instance-running --instance-ids "${INSTANCE_ID}"
        fi
        
        IP=$(get_public_ip "${INSTANCE_ID}")
        echo "INFO: Instance running at ${IP}"
        
        wait_for_ssh "${IP}"
        
        echo ""
        echo "INFO: Connection details:"
        echo "  SSH: ssh admin@${IP}"
        echo "  VNC: vnc://${IP}:5901"
        echo ""
        echo "INFO: Retrieving VNC password..."
        VNC_PASSWORD=$(ssh -o StrictHostKeyChecking=no "admin@${IP}" "sudo cat /root/vm_password.txt" 2>/dev/null || echo "")
        if [[ -n "${VNC_PASSWORD}" ]]; then
            echo "  VNC Password: ${VNC_PASSWORD}"
        else
            echo "  WARNING: Could not retrieve VNC password from /root/vm_password.txt"
        fi
        ;;
    
    stop)
        INSTANCE_ID=$(get_instance_id)
        STATE=$(get_state "${INSTANCE_ID}")
        
        if [[ "${STATE}" == "stopped" ]]; then
            echo "INFO: Instance is already stopped"
        else
            echo "INFO: Stopping instance ${INSTANCE_ID}..."
            aws ec2 stop-instances --instance-ids "${INSTANCE_ID}" >/dev/null
            echo "INFO: Instance stop initiated"
        fi
        ;;
    
    status)
        INSTANCE_ID=$(get_instance_id)
        STATE=$(get_state "${INSTANCE_ID}")
        IP=$(get_public_ip "${INSTANCE_ID}")
        
        echo "Instance ID: ${INSTANCE_ID}"
        echo "State:       ${STATE}"
        echo "Public IP:   ${IP}"
        ;;
    
    ssh)
        INSTANCE_ID=$(get_instance_id)
        STATE=$(get_state "${INSTANCE_ID}")
        
        if [[ "${STATE}" != "running" ]]; then
            echo "ERROR: Instance is ${STATE}. Start it first with: $0 start"
            exit 1
        fi
        
        IP=$(get_public_ip "${INSTANCE_ID}")
        echo "INFO: Connecting to ${IP}..."
        ssh "admin@${IP}"
        ;;
    
    vnc)
        INSTANCE_ID=$(get_instance_id)
        STATE=$(get_state "${INSTANCE_ID}")
        
        if [[ "${STATE}" != "running" ]]; then
            echo "ERROR: Instance is ${STATE}. Start it first with: $0 start"
            exit 1
        fi
        
        IP=$(get_public_ip "${INSTANCE_ID}")
        echo "INFO: Retrieving VNC password..."
        VNC_PASSWORD=$(ssh -o StrictHostKeyChecking=no "admin@${IP}" "sudo cat /root/vm_password.txt" 2>/dev/null || echo "")
        if [[ -n "${VNC_PASSWORD}" ]]; then
            echo "VNC Password: ${VNC_PASSWORD}"
        else
            echo "WARNING: Could not retrieve VNC password from /root/vm_password.txt"
        fi
        echo "INFO: Connecting to VNC at ${IP}:5901"
        nohup "/Applications/VNC Viewer.app/Contents/MacOS/vncviewer" "${IP}:5901" >/dev/null 2>&1 &
        sleep 1
        ;;
    
    info)
        INSTANCE_ID=$(get_instance_id)
        echo "INFO: Full instance details:"
        aws ec2 describe-instances --instance-ids "${INSTANCE_ID}"
        ;;
    
    password)
        INSTANCE_ID=$(get_instance_id)
        STATE=$(get_state "${INSTANCE_ID}")
        
        if [[ "${STATE}" != "running" ]]; then
            echo "ERROR: Instance is ${STATE}. Start it first with: $0 start"
            exit 1
        fi
        
        IP=$(get_public_ip "${INSTANCE_ID}")
        VNC_PASSWORD=$(ssh -o StrictHostKeyChecking=no "admin@${IP}" "sudo cat /root/vm_password.txt" 2>/dev/null || echo "")
        
        if [[ -n "${VNC_PASSWORD}" ]]; then
            echo ""
            echo "=========================================="
            echo "VNC Password: ${VNC_PASSWORD}"
            echo "=========================================="
            echo ""
        else
            echo "ERROR: Could not retrieve password from /root/vm_password.txt"
            echo "The instance may not have been provisioned with the updated cloud-init template."
            exit 1
        fi
        ;;
    
    destroy)
        echo "INFO: Destroying Terraform infrastructure..."
        terraform -chdir="${SCRIPT_DIR}" destroy -var s3_bucket_name=the-vm-garage
        ;;
    
    apply)
        # Default modules include zscaler; override with MODULES env var if needed
        # Example: MODULES='["base","desktop"]' ./aws-vdi.sh apply
        MODULES="${MODULES:-[\"base\",\"devops-tools\",\"desktop\",\"zscaler\"]}"
        echo "INFO: Applying Terraform configuration with modules: ${MODULES}"
        terraform -chdir="${SCRIPT_DIR}" apply \
            -var s3_bucket_name=the-vm-garage \
            -var "modules=${MODULES}"
        ;;
    
    cloud-init-status)
        INSTANCE_ID=$(get_instance_id)
        STATE=$(get_state "${INSTANCE_ID}")
        
        if [[ "${STATE}" != "running" ]]; then
            echo "ERROR: Instance is ${STATE}. Start it first with: $0 start"
            exit 1
        fi
        
        IP=$(get_public_ip "${INSTANCE_ID}")
        echo "INFO: Checking cloud-init status on ${IP}..."
        echo ""
        ssh -o StrictHostKeyChecking=no "admin@${IP}" "sudo cloud-init status --long"
        echo ""
        echo "INFO: Active provision processes:"
        ssh -o StrictHostKeyChecking=no "admin@${IP}" "ps aux | grep -E '(provision|apt-get|dpkg)' | grep -v grep || echo 'None'"
        ;;
    
    cloud-init-logs)
        INSTANCE_ID=$(get_instance_id)
        STATE=$(get_state "${INSTANCE_ID}")
        
        if [[ "${STATE}" != "running" ]]; then
            echo "ERROR: Instance is ${STATE}. Start it first with: $0 start"
            exit 1
        fi
        
        IP=$(get_public_ip "${INSTANCE_ID}")
        
        if [[ "${2:-}" == "follow" || "${2:-}" == "-f" ]]; then
            echo "INFO: Following cloud-init logs from ${IP} (Ctrl+C to stop)..."
            ssh -o StrictHostKeyChecking=no "admin@${IP}" "sudo tail -f /var/log/cloud-init-output.log"
        else
            LINES="${2:-50}"
            echo "INFO: Fetching last ${LINES} lines of cloud-init logs from ${IP}..."
            ssh -o StrictHostKeyChecking=no "admin@${IP}" "sudo tail -${LINES} /var/log/cloud-init-output.log"
        fi
        ;;
    
    *)
        echo "Usage: $0 {start|stop|status|ssh|vnc|password|info|destroy|apply|cloud-init-status|cloud-init-logs}"
        echo ""
        echo "Commands:"
        echo "  start                      - Start instance and wait for SSH"
        echo "  stop                       - Stop instance"
        echo "  status                     - Show instance state and IP"
        echo "  ssh                        - Connect via SSH"
        echo "  vnc                        - Launch VNC Viewer"
        echo "  password                   - Display VNC password"
        echo "  info                       - Show full instance details"
        echo "  destroy                    - Destroy Terraform infrastructure"
        echo "  apply                      - Apply Terraform configuration (default: base,devops-tools,desktop,zscaler)"
        echo "  cloud-init-status          - Check cloud-init provisioning status"
        echo "  cloud-init-logs [N|follow] - Show last N lines (default 50) or follow logs"
        exit 1
        ;;
esac

# aws-vdi/lambda/auto_shutdown.py -- Lambda function for auto-shutdown
#
# Checks CPU utilization over configurable time window.
# Stops instances tagged with AutoShutdown=true if CPU < 5% average.
# Schedule via EventBridge to run every 30 minutes.
#
# Environment variables:
#   IDLE_THRESHOLD_MINUTES - Minutes of low CPU before shutdown (default: 120)
#
# See: ../main.tf, ../README_vdi_option.md

import boto3
import os
from datetime import datetime, timedelta

ec2 = boto3.client("ec2")
cloudwatch = boto3.client("cloudwatch")

IDLE_THRESHOLD_MINUTES = int(os.environ.get("IDLE_THRESHOLD_MINUTES", "120"))
CPU_THRESHOLD = 5.0


def lambda_handler(event, context):
    """
    Find all running instances with AutoShutdown=true tag.
    Check CPU utilization; stop if idle for threshold period.
    """

    # Find all running instances with AutoShutdown=true
    response = ec2.describe_instances(
        Filters=[
            {"Name": "instance-state-name", "Values": ["running"]},
            {"Name": "tag:AutoShutdown", "Values": ["true"]},
        ]
    )

    instances_to_check = []
    for reservation in response["Reservations"]:
        for instance in reservation["Instances"]:
            instances_to_check.append(instance["InstanceId"])

    if not instances_to_check:
        print("INFO: No running instances with AutoShutdown=true found")
        return {"statusCode": 200, "body": "No instances to check"}

    print(
        f"INFO: Found {len(instances_to_check)} instances to check: {instances_to_check}"
    )

    # Check CPU for each instance
    instances_to_stop = []

    for instance_id in instances_to_check:
        if is_idle(instance_id):
            instances_to_stop.append(instance_id)

    # Stop idle instances
    if instances_to_stop:
        print(
            f"INFO: Stopping {len(instances_to_stop)} idle instances: {instances_to_stop}"
        )
        ec2.stop_instances(InstanceIds=instances_to_stop)
        return {"statusCode": 200, "body": f"Stopped instances: {instances_to_stop}"}
    else:
        print("INFO: All instances are active, no action taken")
        return {"statusCode": 200, "body": "All instances active"}


def is_idle(instance_id):
    """
    Check if instance has been idle for the threshold period.
    Idle = average CPU < 5% for the entire period.
    """

    end_time = datetime.utcnow()
    start_time = end_time - timedelta(minutes=IDLE_THRESHOLD_MINUTES)

    # Get CPU metrics for the entire period
    response = cloudwatch.get_metric_statistics(
        Namespace="AWS/EC2",
        MetricName="CPUUtilization",
        Dimensions=[{"Name": "InstanceId", "Value": instance_id}],
        StartTime=start_time,
        EndTime=end_time,
        Period=300,  # 5-minute intervals
        Statistics=["Average"],
    )

    datapoints = response["Datapoints"]

    if not datapoints:
        print(f"WARNING: No CPU metrics for {instance_id}, assuming active")
        return False

    # Calculate average CPU across all datapoints
    avg_cpu = sum(d["Average"] for d in datapoints) / len(datapoints)

    print(
        f"INFO: {instance_id} - Average CPU over {IDLE_THRESHOLD_MINUTES}m: {avg_cpu:.2f}%"
    )

    if avg_cpu < CPU_THRESHOLD:
        print(f"INFO: {instance_id} is idle (CPU < {CPU_THRESHOLD}%)")
        return True
    else:
        print(f"INFO: {instance_id} is active (CPU >= {CPU_THRESHOLD}%)")
        return False

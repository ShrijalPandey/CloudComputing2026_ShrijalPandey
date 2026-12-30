#!/bin/bash
# Step 5: after changing the code, build a new image and restart the app with it
source "$(dirname "$0")/settings.sh"

ID=$(server_id)
if [ -z "$ID" ]; then echo "There is no server. Run 4_server.sh first."; exit 1; fi
bash aws/3_image.sh
COMMAND=$(aws ssm send-command --instance-ids "$ID" --document-name AWS-RunShellScript \
  --parameters commands=/usr/local/bin/run-app --query Command.CommandId --output text)
sleep 3
aws ssm wait command-executed --command-id "$COMMAND" --instance-id "$ID"
echo "DONE: the new version is running"

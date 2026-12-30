#!/bin/bash
# Step 1: create the DynamoDB table that stores the calculations
source "$(dirname "$0")/settings.sh"

if ! aws dynamodb describe-table --table-name $TABLE >/dev/null 2>&1; then
  aws dynamodb create-table --table-name $TABLE \
    --attribute-definitions AttributeName=app,AttributeType=S AttributeName=id,AttributeType=S \
    --key-schema AttributeName=app,KeyType=HASH AttributeName=id,KeyType=RANGE \
    --billing-mode PAY_PER_REQUEST --query TableDescription.TableName --output text
fi
aws dynamodb wait table-exists --table-name $TABLE
echo "DONE: table $TABLE is ready in $REGION"

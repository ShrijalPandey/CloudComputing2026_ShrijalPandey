"""Lambda function: saves and lists calculations in a DynamoDB table."""
import os
import uuid

import boto3
from boto3.dynamodb.conditions import Key

table = boto3.resource("dynamodb").Table(os.environ["TABLE_NAME"])


def lambda_handler(event, context):
    # Save one calculation
    if event["action"] == "save":
        row = event["row"]
        # The time comes first in the id, so the items stay in time order
        item_id = row["time_utc"] + "#" + uuid.uuid4().hex
        table.put_item(Item={**row, "app": "ev", "id": item_id})
        return {"saved": True}

    # Return the 200 newest calculations, newest first
    if event["action"] == "list":
        items = table.query(KeyConditionExpression=Key("app").eq("ev"),
                            ScanIndexForward=False, Limit=200)["Items"]
        return [{k: v for k, v in item.items() if k not in ("app", "id")} for item in items]

    raise ValueError("Unknown action")

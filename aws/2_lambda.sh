#!/bin/bash
# Step 2: create the Lambda function that saves and reads the calculations
source "$(dirname "$0")/settings.sh"

# Allow the function to use only this one table
if [ $LAB = no ]; then
  create_role $LAMBDA_ROLE lambda.amazonaws.com
  aws iam attach-role-policy --role-name $LAMBDA_ROLE \
    --policy-arn arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole
  aws iam put-role-policy --role-name $LAMBDA_ROLE --policy-name use-table \
    --policy-document "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Action\":[\"dynamodb:PutItem\",\"dynamodb:Query\"],\"Resource\":\"arn:aws:dynamodb:$REGION:$ACCOUNT:table/$TABLE\"}]}"
fi

rm -f /tmp/lambda.zip
zip -qj /tmp/lambda.zip lambda/lambda_function.py

if aws lambda get-function --function-name $FUNCTION >/dev/null 2>&1; then
  aws lambda update-function-code --function-name $FUNCTION \
    --zip-file fileb:///tmp/lambda.zip --query FunctionName --output text
  aws lambda wait function-updated-v2 --function-name $FUNCTION
else
  retry aws lambda create-function --function-name $FUNCTION \
    --runtime python3.13 --handler lambda_function.lambda_handler --timeout 10 \
    --role "arn:aws:iam::$ACCOUNT:role/$LAMBDA_ROLE" \
    --environment "Variables={TABLE_NAME=$TABLE}" \
    --zip-file fileb:///tmp/lambda.zip --query FunctionName --output text
  aws lambda wait function-active-v2 --function-name $FUNCTION
fi

# Test it: ask for the saved calculations
test_lambda() {
  aws lambda invoke --function-name $FUNCTION --cli-binary-format raw-in-base64-out \
    --payload '{"action":"list"}' /tmp/answer.json > /tmp/invoke.json || return 1
  if grep -q FunctionError /tmp/invoke.json; then cat /tmp/answer.json >&2; return 1; fi
}
retry test_lambda
echo "Answer from Lambda: $(cat /tmp/answer.json)"
echo "DONE: function $FUNCTION works"

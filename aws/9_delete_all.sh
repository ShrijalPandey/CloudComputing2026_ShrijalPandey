#!/bin/bash
# Delete everything these scripts created. Use it only after your work is marked
source "$(dirname "$0")/settings.sh"

echo "This permanently deletes the server, function, table (with all saved calculations) and image in $REGION."
read -rp "Type DELETE to continue: " answer
[ "$answer" = DELETE ] || { echo "Nothing was deleted."; exit 0; }

set +e
ID=$(server_id)
if [ -n "$ID" ]; then
  aws ec2 terminate-instances --instance-ids $ID --query "TerminatingInstances[].InstanceId" --output text
  aws ec2 wait instance-terminated --instance-ids $ID
fi
aws ec2 delete-security-group --group-name $FIREWALL
aws lambda delete-function --function-name $FUNCTION
aws dynamodb delete-table --table-name $TABLE --query TableDescription.TableName --output text
aws ecr delete-repository --repository-name $REPO --force --query repository.repositoryName --output text
aws logs delete-log-group --log-group-name /aws/lambda/$FUNCTION
if [ $LAB = no ]; then
  aws iam remove-role-from-instance-profile --instance-profile-name $PROFILE --role-name $SERVER_ROLE
  aws iam delete-instance-profile --instance-profile-name $PROFILE
  for policy in AmazonEC2ContainerRegistryReadOnly AmazonSSMManagedInstanceCore; do
    aws iam detach-role-policy --role-name $SERVER_ROLE --policy-arn arn:aws:iam::aws:policy/$policy
  done
  aws iam delete-role-policy --role-name $SERVER_ROLE --policy-name call-lambda
  aws iam delete-role --role-name $SERVER_ROLE
  aws iam detach-role-policy --role-name $LAMBDA_ROLE --policy-arn arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole
  aws iam delete-role-policy --role-name $LAMBDA_ROLE --policy-name use-table
  aws iam delete-role --role-name $LAMBDA_ROLE
fi
echo "Finished. Read any errors above, then check the EC2 page to be sure nothing is running."

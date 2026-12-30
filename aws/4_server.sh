#!/bin/bash
# Step 4: create the EC2 server and run the Docker container on it
source "$(dirname "$0")/settings.sh"

if [ -n "$(server_id)" ]; then
  echo "The server already exists: $(server_id)"; exit 0
fi

# Allow the server to download the image, call the Lambda function and be managed from AWS
if [ $LAB = no ]; then
  create_role $SERVER_ROLE ec2.amazonaws.com
  for policy in AmazonEC2ContainerRegistryReadOnly AmazonSSMManagedInstanceCore; do
    aws iam attach-role-policy --role-name $SERVER_ROLE --policy-arn arn:aws:iam::aws:policy/$policy
  done
  aws iam put-role-policy --role-name $SERVER_ROLE --policy-name call-lambda \
    --policy-document "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Action\":\"lambda:InvokeFunction\",\"Resource\":\"arn:aws:lambda:$REGION:$ACCOUNT:function:$FUNCTION\"}]}"
  if ! aws iam get-instance-profile --instance-profile-name $PROFILE >/dev/null 2>&1; then
    aws iam create-instance-profile --instance-profile-name $PROFILE --query InstanceProfile.InstanceProfileName --output text
    aws iam add-role-to-instance-profile --instance-profile-name $PROFILE --role-name $SERVER_ROLE
  fi
fi

# Firewall: only port 80 (web) is open
VPC=$(aws ec2 describe-vpcs --filters Name=is-default,Values=true --query "Vpcs[0].VpcId" --output text)
GROUP=$(aws ec2 describe-security-groups --filters Name=group-name,Values=$FIREWALL Name=vpc-id,Values="$VPC" \
  --query "SecurityGroups[0].GroupId" --output text)
if [ "$GROUP" = None ]; then
  GROUP=$(aws ec2 create-security-group --group-name $FIREWALL --description "Web access" --vpc-id "$VPC" \
    --query GroupId --output text)
  aws ec2 authorize-security-group-ingress --group-id "$GROUP" --protocol tcp --port 80 --cidr 0.0.0.0/0 \
    --query Return --output text
fi

# These commands run by themselves when the server starts for the first time
cat > /tmp/start.sh <<END
#!/bin/bash
dnf install -y docker
systemctl enable --now docker

cat > /usr/local/bin/run-app <<'APP'
#!/bin/bash
set -eo pipefail
aws ecr get-login-password --region $REGION | docker login --username AWS --password-stdin ${IMAGE%%/*}
docker pull $IMAGE
docker rm -f ev-app 2>/dev/null || true
docker run -d --name ev-app --restart unless-stopped -p 80:5000 \
  -e LAMBDA_NAME=$FUNCTION -e AWS_DEFAULT_REGION=$REGION $IMAGE
APP
chmod +x /usr/local/bin/run-app
until /usr/local/bin/run-app; do sleep 10; done
END

retry aws ec2 run-instances --instance-type t3.micro \
  --image-id resolve:ssm:/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 \
  --iam-instance-profile Name=$PROFILE --security-group-ids "$GROUP" \
  --metadata-options HttpTokens=required,HttpPutResponseHopLimit=2 \
  --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=$SERVER}]" \
  --user-data file:///tmp/start.sh --query "Instances[0].InstanceId" --output text

ID=$(server_id)
aws ec2 wait instance-running --instance-ids "$ID"
IP=$(aws ec2 describe-instances --instance-ids "$ID" --query "Reservations[0].Instances[0].PublicIpAddress" --output text)

echo "Server is running. Waiting for the app to start (2-5 minutes)..."
for n in $(seq 1 40); do
  if curl -fs -m 5 "http://$IP/" >/dev/null; then
    echo "DONE: open http://$IP"; exit 0
  fi
  sleep 10
done
echo "The app has not answered yet. Try http://$IP again in a few minutes."
exit 1

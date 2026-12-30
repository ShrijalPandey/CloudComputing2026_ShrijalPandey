#!/bin/bash
# Step 3: build the Docker image and upload it to Amazon ECR
source "$(dirname "$0")/settings.sh"

if ! aws ecr describe-repositories --repository-names $REPO >/dev/null 2>&1; then
  aws ecr create-repository --repository-name $REPO --query repository.repositoryUri --output text
fi

aws ecr get-login-password | docker login --username AWS --password-stdin "${IMAGE%%/*}"
docker build --platform linux/amd64 -t "$IMAGE" .
docker push "$IMAGE"
echo "DONE: image is in ECR: $IMAGE"

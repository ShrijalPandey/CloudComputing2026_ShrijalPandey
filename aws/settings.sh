# Names used by all the scripts
set -euo pipefail
export AWS_PAGER=""
cd "$(dirname "${BASH_SOURCE[0]}")/.."

REGION="${AWS_REGION:-$(aws configure get region)}"
export AWS_DEFAULT_REGION="$REGION"
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)

TABLE=ev-calculations
FUNCTION=ev-save-calculations
REPO=ev-charging-cost
IMAGE="$ACCOUNT.dkr.ecr.$REGION.amazonaws.com/$REPO:latest"
SERVER=ev-charging-cost
FIREWALL=ev-charging-cost-web
LAMBDA_ROLE=ev-lambda-role
SERVER_ROLE=ev-server-role

# AWS Academy accounts cannot create roles, so they use the ready-made LabRole
if aws iam get-role --role-name LabRole >/dev/null 2>&1; then
  LAB=yes; LAMBDA_ROLE=LabRole; PROFILE=LabInstanceProfile
else
  LAB=no; PROFILE=$SERVER_ROLE
fi

# Id of the running server (empty if there is none)
server_id() {
  aws ec2 describe-instances \
    --filters "Name=tag:Name,Values=$SERVER" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
    --query "Reservations[].Instances[].InstanceId" --output text
}

# Create a role that one AWS service can use
create_role() {
  aws iam get-role --role-name "$1" >/dev/null 2>&1 && return 0
  aws iam create-role --role-name "$1" --query Role.RoleName --output text \
    --assume-role-policy-document "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Principal\":{\"Service\":\"$2\"},\"Action\":\"sts:AssumeRole\"}]}"
}

# Try a command again for up to 2 minutes, because new roles need time to become ready
retry() {
  local n
  for n in $(seq 1 12); do
    "$@" 2>/tmp/last-error && return 0
    echo "Not ready yet, trying again..."; sleep 10
  done
  cat /tmp/last-error; return 1
}

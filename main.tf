terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"
}

# ---------- Network ----------

# Private network for the project
resource "aws_vpc" "ev" {
  cidr_block = "10.0.0.0/16"
  tags       = { Name = "ev-vpc" }
}

# Part of the network where the server lives
resource "aws_subnet" "ev" {
  vpc_id                  = aws_vpc.ev.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = "us-east-1a"
  map_public_ip_on_launch = true
  tags                    = { Name = "ev-subnet" }
}

# Connects the network to the internet
resource "aws_internet_gateway" "ev" {
  vpc_id = aws_vpc.ev.id
  tags   = { Name = "ev-gateway" }
}

resource "aws_route_table" "ev" {
  vpc_id = aws_vpc.ev.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.ev.id
  }
  tags = { Name = "ev-routes" }
}

resource "aws_route_table_association" "ev" {
  subnet_id      = aws_subnet.ev.id
  route_table_id = aws_route_table.ev.id
}

# Firewall: visitors can only use port 80 (web)
resource "aws_security_group" "ev" {
  name   = "ev-firewall"
  vpc_id = aws_vpc.ev.id

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# ---------- EC2 server ----------

# Newest Amazon Linux 2023
data "aws_ssm_parameter" "linux" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

locals {
  app_files = ["Dockerfile", "requirements.txt", "main.py", "page.html", "requests.html"]
}

resource "aws_instance" "ev" {
  ami                    = data.aws_ssm_parameter.linux.insecure_value
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.ev.id
  vpc_security_group_ids = [aws_security_group.ev.id]
  iam_instance_profile   = "LabInstanceProfile"
  tags                   = { Name = "ev-server" }

  # Runs once when the server starts: install Docker, copy the app, run it
  user_data = <<-EOT
    #!/bin/bash
    dnf install -y docker
    systemctl enable --now docker
    mkdir /app && cd /app
    ${join("\n", [for f in local.app_files : "echo ${base64gzip(file(f))} | base64 -d | gunzip > ${f}"])}
    docker build -t ev-app .
    docker run -d --name ev-app --restart unless-stopped -p 80:5000 -e AWS_DEFAULT_REGION=us-east-1 -e LAMBDA_NAME=${aws_lambda_function.ev.function_name} ev-app
  EOT

  # Make a new server when the app changes
  user_data_replace_on_change = true

  # Lets the Docker container use the lab role
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  # Wait for the internet connection
  depends_on = [aws_route_table_association.ev]
}

# ---------- Lambda and database ----------

# Table that keeps the calculations
resource "aws_dynamodb_table" "ev" {
  name         = "ev-calculations"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "app"
  range_key    = "id"

  attribute {
    name = "app"
    type = "S"
  }
  attribute {
    name = "id"
    type = "S"
  }
}

data "archive_file" "ev" {
  type        = "zip"
  source_file = "lambda/lambda_function.py"
  output_path = "lambda.zip"
}

data "aws_caller_identity" "me" {}

# Function that saves and reads the calculations
resource "aws_lambda_function" "ev" {
  function_name    = "ev-save-calculations"
  role             = "arn:aws:iam::${data.aws_caller_identity.me.account_id}:role/LabRole"
  runtime          = "python3.13"
  handler          = "lambda_function.lambda_handler"
  filename         = data.archive_file.ev.output_path
  source_code_hash = data.archive_file.ev.output_base64sha256
  timeout          = 10

  environment {
    variables = { TABLE_NAME = aws_dynamodb_table.ev.name }
  }
}

# Address of the app
output "app_url" {
  value = "http://${aws_instance.ev.public_ip}"
}

# Terragrunt Stacks Documentation

## Overview
Terragrunt stacks are an organisational approach to managing infrastructure-as-code using Terragrunt. They allow the grouping of related Terraform modules into logical units that can be managed independently. This approach simplifies the deployment and maintenance of infrastructure by separating concerns and promoting modularity.

## What Are Terragrunt Stacks?
A Terragrunt stack represents a collection of Terraform modules and configurations that work together to provision a specific part of your infrastructure.

In this repository a stack is a folder of Terragrunt units that are planned and applied together with `terragrunt run-all`, for example `non-prod/eu-west-1/demo/common/networking`.

### Key Characteristics of Terragrunt Stacks:
- **Modular**: Each stack operates as an independent unit with its own configuration and state.
- **Reusable**: Common components (e.g., networking or IAM roles) can be reused across multiple stacks.
- **Scalable**: New stacks can be added as the infrastructure grows or changes.
- **Environment-Specific**: Stacks can be configured for different environments (e.g., dev, non-prod, prod) using Terragrunt's `inputs` and `dependency` blocks.

## Why Use Terragrunt Stacks?
Terragrunt stacks bring several benefits to managing your infrastructure:

1. **Simplified Management**:
   - Reduce complexity by organising infrastructure into logical units.
   - Manage dependencies between stacks explicitly.

2. **Consistency Across Environments**:
   - Define reusable modules and configuration patterns.
   - Ensure consistency across regions or environments using Terragrunt’s environment-based directory structure.

3. **Automation-Friendly**:
   - Easily integrate with CI/CD pipelines for automated provisioning and deployment.

4. **Reduced Blast Radius**:
   - Limit the impact of changes to a single stack, minimising risk in production environments.

## Setting Up Terragrunt Stacks
1. **Directory Structure**:
   Stacks are organised in directories by account, region and environment. This repository looks like this:
   ```plaintext
   non-prod/
   ├── account.hcl
   ├── eu-west-1/
   │   ├── region.hcl
   │   ├── demo/
   │   │   ├── env.hcl
   │   │   ├── cluster/         # ECS cluster, ECS services, Cloud Map
   │   │   └── common/
   │   │       ├── networking/  # VPC, NLB, API Gateway, bastion, CloudFront
   │   │       ├── security/    # certificate lookup, security groups
   │   │       └── storage/     # RDS, S3
   │   └── local/               # LocalStack example
   └── us-east-1/
       ├── region.hcl
       └── demo/                # certificate lookup for CloudFront
   ```

2. **Mocking Dependencies**:
   Mocking dependencies is necessary because running a `run-all plan` command in Terragrunt can break if required resources do not exist. For example, a stack may depend on outputs from another stack (e.g., VPC ID, subnets). During testing or local development, you can use mocked values to avoid failures.

   To mock dependencies, use tools like [LocalStack](https://localstack.cloud/) to emulate AWS services, or define placeholder outputs in your Terragrunt configurations. This ensures that `plan-all` succeeds without requiring actual resources to be provisioned.

   Example, from `common/networking/vpc/terragrunt.hcl`:
   ```hcl
   dependency az {
     config_path = "../azs"

     mock_outputs = {
       available_azs = ["us-east-1a", "us-east-1b"]
     }
   }
   ```

   Only the VPC unit has mock outputs today. The other units have none.

3. **Automating Deployment**:
   The stack workflow is [`.github/workflows/deploy-stack-demo.yml`](../../.github/workflows/deploy-stack-demo.yml). It is started by hand and takes the stack folder as an input. It runs `terragrunt run-all plan`, waits for a manual approval, then runs `terragrunt run-all apply`. Only `common/networking` is offered. It does not detect changed directories.

## Example: the networking stack

`non-prod/eu-west-1/demo/common/networking` holds these units: `azs`, `vpc`, `nlb`, `api-gateway`, `bastion`, `bastion-eip` and `cloudfront/demo-app`. Each has its own `terragrunt.hcl` and its own state file.

Units name the outputs they need from other units in `dependency` blocks. From `api-gateway/terragrunt.hcl`:

```hcl
dependency "vpc" {
  config_path = "../vpc"
}

dependency "nlb" {
  config_path = "../nlb"
}

dependency "gateway-sg" {
  config_path = "../../security/groups/gateway-sg"
}
```

The last one points outside the networking folder, so the networking stack is not self-contained.


## Learn More
- [Terragrunt Documentation](https://terragrunt.gruntwork.io/docs/)
- [Terraform Modules Best Practices](https://www.terraform.io/docs/modules/index.html)
- [LocalStack Documentation](https://localstack.cloud/docs/)

By using Terragrunt stacks, you can effectively manage your infrastructure, ensure consistency across environments, and simplify deployments. This approach is ideal for large-scale, multi-environment setups.


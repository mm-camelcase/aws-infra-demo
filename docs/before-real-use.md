# Before real use

This repo demonstrates a layout and a pipeline. These are the settings to change before you run anything like it for real. Each one names its place in the code.

- **Turn on RDS storage encryption.** The demo sets `storage_encrypted = false` in `common/storage/rds/db`.
- **Remove the internet route from the database subnets.** The demo sets `create_database_internet_gateway_route = true` in `common/networking/vpc`. The instance is not publicly accessible, and its security groups admit only the bastion and the ECS services.
- **Put an authorizer on the catch-all route to Keycloak.** `ANY /{proxy+}` forwards every path that is not a todo route to Keycloak, including the admin console paths.
- **Add a web application firewall** in front of CloudFront and the API.
- **Close SSH on the bastion and narrow its role.** The demo opens port 22 to one allow-listed address, gives the instance a key pair and gives its role `AmazonSSMFullAccess`. See [Bastion access](../README.md#bastion-access).
- **Point the ECS services at a release of the community module.** Both use a fork of `terraform-aws-modules/terraform-aws-ecs`, pinned to a commit from the branch `fix-inference-block`.
- **Pin the tools and add a lock file.** The demo uses Terraform 1.10.3, Terragrunt 0.71.1 and AWS provider `>= 5.81` with no upper bound.
- **Add `validate` and `plan` to the checks.** `make check` checks formatting.
- **Build a second environment before you rely on the layout for more than one.** The demo has one environment, in one account.

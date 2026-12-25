# AWS Infrastructure Demo

A small AWS platform written in Terragrunt: a Vue front end on S3 and CloudFront, a Spring Boot API and Keycloak on ECS Fargate behind an API Gateway HTTP API, and PostgreSQL on RDS. Changes are applied by a GitHub Actions pipeline that plans, waits for a person to approve, then applies the saved plan.

What I designed and wrote here: the Terragrunt layout (`root.hcl` plus one folder and one state file per stack), the private path from API Gateway through a VPC link and an internal NLB to Fargate with a JWT check at the gateway, and the pipeline. Most other stacks are inputs to community Terraform modules.

Status: built between December 2024 and February 2025, last changed in July 2025. It is one environment in one AWS account. **The hosted demo is offline.** See [Known gaps](#known-gaps) for what a reviewer will find.

## Contents

- [The change pipeline](#the-change-pipeline)
- [Architecture](#architecture)
  - [Routes and authentication](#routes-and-authentication)
  - [What the code builds](#what-the-code-builds)
  - [Application flow](#application-flow)
- [Domains](#domains)
- [Environments](#environments)
- [Accessing cloud resources](#accessing-cloud-resources)
  - [Bastion access](#bastion-access)
  - [Database access](#database-access)
  - [ECS container access](#ecs-container-access)
- [Workflows](#workflows)
- [Database and Keycloak setup](#database-and-keycloak-setup)
- [Local testing with LocalStack](#local-testing-with-localstack)
- [Known gaps](#known-gaps)

## The change pipeline

Infrastructure changes go through [`.github/workflows/deploy-resource-demo.yml`](.github/workflows/deploy-resource-demo.yml). It is started by hand and runs these jobs in order:

1. **Authenticate.** Every job that touches AWS assumes an IAM role through GitHub OIDC. The workflows use no stored AWS keys. See [GitHub Actions authentication](docs/02-github-actions-auth/README.md).
2. **Check.** `terragrunt hclfmt --terragrunt-check` and `terragrunt validate`.
3. **Plan.** `terragrunt run-all plan` writes a plan file. `tfplandoc` turns it into a summary on the run page. The plan file is uploaded as an artifact.
4. **Approve.** The `approval` job targets the `demo` GitHub environment. With required reviewers set on that environment, the run stops here until a person approves it.
5. **Apply.** The apply job downloads the saved plan file and applies it. Destroy works the same way from a `plan -destroy` file.

<table>
  <tr>
    <th>Approval gate</th>
    <th>Plan summary</th>
  </tr>
  <tr>
    <td valign="top"><img src="assets/images/workflow3.png" width="460" alt="GitHub Actions run graph with Setup Environment, Validate Terragrunt Configuration and Generate Plan complete and the approval job waiting for review. In front of it, the Review pending deployments dialog for the demo environment with Reject and Approve and deploy buttons."/></td>
    <td valign="top"><img src="assets/images/workflow2.png" width="300" alt="Job summary of a plan for the example S3 bucket: a colour key for create, read, update, delete, no-op and forget, then a table of two resources to create and ten new outputs."/></td>
  </tr>
</table>

Two things the pipeline depends on are not files in this repository: the required-reviewers rule on the `demo` environment, which is a repository setting, and the IAM role with its policy, which were created by hand.

## Architecture

The diagram shows only what the HCL in this repository builds.

```mermaid
flowchart LR
    browser["Browser"]
    operator["Operator"]
    cf["CloudFront distribution<br/>app domain"]
    s3[("S3 bucket<br/>Vue app build")]
    apigw["API Gateway HTTP API<br/>API and auth domains<br/>JWT authorizer"]

    subgraph vpc["VPC, two availability zones"]
        subgraph private["Private subnets"]
            vpclink["VPC link"]
            l8080["Internal NLB<br/>listener TCP 8080"]
            l8090["Internal NLB<br/>listener TCP 8090"]
            subgraph ecs["ECS cluster, Fargate and Fargate Spot"]
                todo["todo-service<br/>Spring Boot"]
                keycloak["keycloak-service<br/>Keycloak"]
            end
        end
        subgraph database["Database subnets"]
            rds[("RDS PostgreSQL 16<br/>todo and Keycloak databases")]
        end
        subgraph public["Public subnets"]
            bastion["Bastion EC2<br/>Elastic IP, SSM role"]
            nat["NAT gateway"]
        end
    end

    browser -->|"HTTPS"| cf
    cf -->|"origin access control"| s3
    browser -->|"HTTPS"| apigw
    apigw ==>|"JWT required<br/>GET, POST /api/todos<br/>GET, PUT, DELETE /api/todos/{id}"| vpclink
    apigw -.->|"No authorizer<br/>ANY /{proxy+}<br/>every other path"| vpclink
    vpclink ==> l8080
    vpclink -.-> l8090
    l8080 ==> todo
    l8090 -.-> keycloak
    todo -->|"5432"| rds
    keycloak -->|"5432"| rds
    operator -->|"SSM Session Manager"| bastion
    operator -.->|"SSH port 22 from<br/>one allow-listed address"| bastion
    bastion -->|"port forward 5432"| rds
```

Thick arrows from API Gateway are the routes that need a valid JWT. The dotted arrow from API Gateway is the route with no authorizer.

Not drawn: the Cloud Map namespace, CloudWatch log groups, the ACM certificate lookups and the SSM parameters the tasks read at start.

### Routes and authentication

Defined in [`api-gateway/main.tf`](non-prod/eu-west-1/demo/common/networking/api-gateway/main.tf).

| Route | Check at the gateway | Target |
| --- | --- | --- |
| `GET /api/todos`, `POST /api/todos` | JWT authorizer | todo-service |
| `GET`, `PUT`, `DELETE /api/todos/{id}` | JWT authorizer | todo-service |
| `ANY /{proxy+}` (every other path) | None | keycloak-service |

The JWT authorizer checks the issuer (the Keycloak realm `demo-realm`) and the audience. The catch-all route is passed to Keycloak with no check at the gateway. Keycloak needs its login and token paths to be public, but this route forwards everything else as well. See [Known gaps](#known-gaps).

### What the code builds

All paths are under `non-prod/eu-west-1/demo/` unless stated.

| Area | What is built | Where |
| --- | --- | --- |
| Network | VPC with public, private and database subnets in two availability zones, one NAT gateway | `common/networking/vpc`, `azs` |
| Front end | S3 bucket with a policy that lets the CloudFront distribution read it (origin access control). CloudFront redirects HTTP to HTTPS | `common/storage/s3/demo-app`, `common/networking/cloudfront/demo-app` |
| API entry | HTTP API, JWT authorizer, VPC link, custom domains, access logs to CloudWatch | `common/networking/api-gateway` |
| Load balancing | Internal network load balancer with one TCP listener per service | `common/networking/nlb` |
| Compute | ECS cluster on Fargate and Fargate Spot, two services, ECS Exec enabled | `cluster/ecs-cluster`, `cluster/ecs-services` |
| Service discovery | Cloud Map private DNS namespace, todo-service registered | `cluster/service-discovery/cloud-map` |
| Database | RDS PostgreSQL 16.3, not publicly accessible, master password managed by RDS in Secrets Manager | `common/storage/rds/db` |
| Access | Bastion EC2 instance with an SSM role and an Elastic IP | `common/networking/bastion`, `bastion-eip` |
| Security groups | One stack per group or rule | `common/security/groups`, `group-rules` |
| Certificates | Lookups of an existing ACM wildcard certificate | `common/security/cert`, `non-prod/us-east-1/demo/common/security/cert` |

Terragrunt keeps the remote state, provider and tags in one [`root.hcl`](root.hcl). Each stack has its own state file and names its inputs from other stacks in `dependency` blocks. Most stacks are inputs to `terraform-aws-modules` community modules pinned to a release tag. The ECS service module is the exception, see [Known gaps](#known-gaps).

Created by hand and not in this repository:

- The GitHub OIDC provider, the IAM role the workflows assume and its policy.
- The ACM certificate and the DNS records.
- The SSM Parameter Store values the ECS tasks read as secrets (database host, names, users and passwords).
- The ECR repository and image for todo-service. Keycloak is pulled from `quay.io`.
- The bastion EC2 key pair.
- The databases and users inside RDS, and the Keycloak realm. See [Database and Keycloak setup](#database-and-keycloak-setup).
- On a new account, the ECS service-linked role: `aws iam create-service-linked-role --aws-service-name ecs.amazonaws.com`.

### Application flow

1. The browser loads the Vue app from CloudFront. Code: [demo-app](https://github.com/mm-camelcase/demo-app).
2. The app sends the user to Keycloak to sign in, using the OAuth 2.0 authorization code flow with PKCE. The client is a public client, see [`realm-export.json`](docs/05-keycloak-init/realm-export.json).
3. The app calls the todo API with the access token. API Gateway checks the token before the request reaches the Spring Boot service on Fargate. Code: [todo-service](https://github.com/mm-camelcase/todo-service).

## Domains

**The hosted demo is offline.** The authentication and API hosts no longer resolve, so the front end cannot sign in.

When it ran, DNS was managed outside AWS, with CNAME records pointing at the AWS resources:

| Service | Host | Served by |
| --- | --- | --- |
| Front end (Vue app) | `app.camelcase.club` | CloudFront in front of S3 |
| Authentication (Keycloak) | `auth.camelcase.club` | API Gateway custom domain, catch-all route to keycloak-service |
| Backend API | `api.camelcase.club` | API Gateway custom domain, todo routes behind the JWT authorizer |

## Environments

There is one environment, `demo`, in one AWS account.

The folder layout is `non-prod/<region>/<environment>/<stack>`. `root.hcl` reads `account.hcl`, `region.hcl` and `env.hcl` from the parent folders, so a second environment or account would be another folder with its own files. That has not been built or tested here.

- `non-prod/eu-west-1/demo` is the demo environment.
- `non-prod/us-east-1/demo` holds only the lookup of the ACM certificate that CloudFront needs in `us-east-1`.
- `non-prod/eu-west-1/local` is one S3 bucket example for LocalStack.

## Accessing cloud resources

| Resource | Access method | Notes |
| --- | --- | --- |
| Bastion | AWS Systems Manager Session Manager | See the SSH note under Bastion access. |
| ECS services | API Gateway for the APIs, ECS Exec for a shell in a container | The todo routes need a JWT. |
| Database | Port forwarding through the bastion with Session Manager | The RDS instance is not publicly accessible. |

### Bastion access

The bastion is an EC2 instance in a public subnet with an SSM instance profile. Sessions are started with Session Manager, which is controlled by IAM and needs no SSH key. Session starts are recorded in CloudTrail.

The code also does three things that Session Manager does not need:

- `bastion-sg` opens SSH port 22 to one allow-listed address. The address in this repository is a placeholder.
- The instance is created with an EC2 key pair, `bastion-key-pair`, that was made by hand.
- The instance role has `AmazonSSMFullAccess` as well as `AmazonSSMManagedInstanceCore`.

```bash
ec2_bridge_id=<instance-id>   # EC2 bastion instance ID

aws ssm start-session --target $ec2_bridge_id
```

### Database access

Database access is by Session Manager port forwarding.

```bash
ec2_bridge_id=<instance-id>   # EC2 bastion instance ID
db_url=<rds-endpoint>         # RDS endpoint host name

## PostgreSQL
aws ssm start-session \
    --target $ec2_bridge_id \
    --document-name AWS-StartPortForwardingSessionToRemoteHost \
    --parameters "{\"host\":[\"${db_url}\"],\"portNumber\":[\"5432\"], \"localPortNumber\":[\"5432\"]}"
```

- Set `ec2_bridge_id` and `db_url` to your own values.
- Connect to the database on `localhost`.

<img src="assets/images/db_connection.png" width="400" alt="DBeaver PostgreSQL connection settings with host localhost, port 5432, database todo_service_db and user todo_user."/>

### ECS container access

```bash
env=demo
service_name=keycloak-service

task_arn=$(aws ecs list-tasks --cluster "${env}-cc-infra-cluster" --service-name ${env}-cc-infra-${service_name} --query "taskArns[]" --output text)

aws ecs execute-command \
  --cluster "${env}-cc-infra-cluster" \
  --task $task_arn \
  --container $service_name \
  --command "sh" \
  --interactive \
  --region eu-west-1
```

## Workflows

There are two workflows. Both are started by hand.

1. **Resource workflow** (recommended), [`deploy-resource-demo.yml`](.github/workflows/deploy-resource-demo.yml). Runs one stack folder, such as an S3 bucket or the RDS database. This is the pipeline described in [The change pipeline](#the-change-pipeline).
2. **Stack workflow** (experimental), [`deploy-stack-demo.yml`](.github/workflows/deploy-stack-demo.yml). Runs `terragrunt run-all` over a folder of stacks. Only `common/networking` is offered. It has the same jobs but does not write the plan summary to the run page. See [Terragrunt stacks](docs/03-stacks/README.md).

<img src="assets/images/workflow1.png" width="300" alt="Run workflow form with three inputs: action set to apply, resource set to common/storage/s3/example-bucket and AWS region set to eu-west-1."/>

- The action (`plan`, `apply` or `destroy`), the resource and the region are picked from fixed choice lists in the workflow file. A new stack has to be added to the list.
- For `us-east-1` only `common/security/cert` exists.
- Choosing `plan` stops after the plan summary. `apply` and `destroy` go on to the approval job.
- The check and plan jobs run in a container image built from [`.github/runners/Dockerfile`](.github/runners/Dockerfile), which adds `tfplandoc` to a Terraform and Terragrunt base image. The apply and destroy jobs use the base image.
- The IAM role the workflows assume, and its policy, are not in this repository, so its permissions cannot be reviewed here.

## Database and Keycloak setup

Once the RDS instance exists, the databases and users are created by hand. See [database init](docs/04-rds-db-init/README.md).

The Keycloak realm is imported by hand from a realm export. See [Keycloak setup](docs/05-keycloak-init/README.md).

## Local testing with LocalStack

One example runs against [LocalStack](https://localstack.cloud/): the S3 bucket stack under `non-prod/eu-west-1/local`. `root.hcl` points the provider and the state backend at `localhost:4566` when the environment is `local`.

Nothing else in the demo has a LocalStack setup. Authentication, the API and the ECS services are defined for AWS only.

See the [LocalStack guide](docs/01-localstack/README.md).

`make check` runs the format checks (`terraform fmt` and `terragrunt hclfmt`) offline. It does not validate or plan, and it needs no AWS access.

## Known gaps

This is a demo. A reviewer will find these, and none of them has been fixed in the code:

- **RDS storage is not encrypted.** `storage_encrypted = false` in `common/storage/rds/db`.
- **Database subnets have a route to the internet gateway.** `create_database_internet_gateway_route = true` in `common/networking/vpc`. The instance is not publicly accessible and its security groups admit only the bastion and the ECS services, but the route should not be there.
- **The catch-all route to Keycloak has no authorizer.** `ANY /{proxy+}` forwards every path that is not a todo route to Keycloak, including the admin console paths.
- **No WAF.** There is no web application firewall in front of CloudFront or the API.
- **The bastion allows SSH.** Port 22 is open to one allow-listed address, the instance has a key pair, and its role has `AmazonSSMFullAccess`. See [Bastion access](#bastion-access).
- **The ECS services use a fork of the community module on a branch.** Both services point at a fork of `terraform-aws-modules/terraform-aws-ecs` on the branch `fix-inference-block`, not a tag or a commit. The code comment says to go back to upstream. That has not been done.
- **Tool versions are from early 2025.** Terraform 1.10.3, Terragrunt 0.71.1, AWS provider `>= 5.81` with no upper bound and no lock file. Module versions are from the same period.

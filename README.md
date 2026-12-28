# Minecraft On Demand

A Terraform configuration to run
[docker-minecraft-server](https://github.com/itzg/docker-minecraft-server) in
AWS behind [lazymc](https://github.com/timvisee/lazymc).

## Features

- Wake the server by joining from Minecraft. Checking the server list shows
  its status without waking it.
- Shut down automatically after the last player leaves. The idle timeout
  defaults to 20 minutes.
- Control who can join with separate lists for Java and Bedrock players.
- Enable Bedrock cross-play with Geyser and Floodgate, and optionally let
  console players find the server through Xbox Friends.
- Manage Fabric mods and Minecraft versions with a local [packwiz](https://packwiz.infra.link/) modpack.
- Keep the world across server replacements, with daily backups.
- Run Minecraft console commands from your terminal with `./mc`.

## AWS setup

**Route 53 and Lightsail** give players a stable address. Route 53 points
the server hostname at the static IP of a small, always-on Lightsail instance.
It runs lazymc, which answers server list requests even while the EC2 instance
hosting Minecraft sleeps.

**EC2** runs Minecraft in Docker. When someone tries to join with a name on the
allowlist, the proxy starts the instance and forwards connections to its
current public IP.

The EC2 security group accepts Minecraft traffic only from the proxy.
Administrators use AWS Systems Manager Session Manager to access the host
and run Minecraft commands over RCON via the `./mc` script.

**EBS** stores Minecraft data on a separate encrypted volume mounted at
`/srv/minecraft`. Amazon Data Lifecycle Manager takes a daily snapshot and
keeps the latest seven.

When the idle timeout expires, the proxy stops the EC2 instance. EC2 compute
charges stop, but Lightsail, storage, snapshots and DNS still incur charges.

## Setup

Install Terraform 1.10 or later, AWS CLI v2, [Pike 1.0.17](https://github.com/JamesWoolfenden/pike/releases/tag/v1.0.17),
`jq`, Git and Docker. Run the commands below from the repository root.

### Configure IAM permissions

Use separate AWS IAM Identity Center permission sets for reviewing and
applying Terraform changes. Start by generating the plan policy:

```sh
terraform -chdir=infra init -backend=false
MINECRAFT_ACCOUNT_ID=123456789012 bash iam/policy.sh plan
```

Replace the example account ID with the deployment account. Review the JSON
and add it as the inline policy for a custom permission set
named `minecraft-plan`. Assign it to your user or group in the target AWS
account, then configure the matching CLI profile:

```sh
aws configure sso --profile minecraft-plan
```

The next command reads the account ID from that profile to scope the apply
policy to your account:

```sh
bash iam/policy.sh apply
```

Review the JSON and repeat the permission set and account assignment steps
for `minecraft-apply`. Grant it only to people who should be able to deploy
changes.

```sh
aws configure sso --profile minecraft-apply
```

### Initialize shared state

Deploy the `aws-foundation` CDK stack first. Use the default workspace.
The `minecraft-plan` role can read state and acquire locks; only the apply
role can update state. Both can read the proxy secret in state.

```sh
account=$(aws configure get sso_account_id --profile minecraft-plan)
aws sso login --profile minecraft-apply
AWS_PROFILE=minecraft-apply terraform -chdir=infra init \
  -backend-config="bucket=terraform-state-$account"
```

**Existing local state:** before ordinary init, follow the foundation migration
checklist. Freeze writers, make encrypted independent backups and verify that
`mod/terraform.tfstate` has no S3 history. Add `-migrate-state` to the init
command above in the original checkout. Review the copy prompt, compare
resource IDs and check the plan against the baseline before applying anything.

`./mc` discovers a single EC2 host through its instance profile. Configure
`minecraft-operator` with the server region. It needs no state access.
Generate the operator policy with `bash iam/policy.sh operator` after signing
in to `minecraft-plan` and initializing the backend.

### Configure the server

```sh
cp infra/terraform.tfvars.example infra/terraform.tfvars
```

Edit `infra/terraform.tfvars`:

- Set `domain_name` to your parent domain, e.g. `example.com`. The default
  server address will be `minecraft.example.com`. If the parent zone is in
  Route 53 in the same account, set `manage_parent_ns_record = true` to
  delegate the subdomain automatically.
- Replace `YourUsername` in `allowed_players` and `OPS` with your Java
  username. Add other players to `allowed_players` using their exact names.
  Only include server administrators in `OPS`.
- Choose an `aws_region` and `server_availability_zone` that offer your
  instance type. The default `c8a.xlarge` needs four available Standard
  On-Demand vCPUs. The world disk stays in the zone you choose.

### Deploy

Start Docker so Terraform can build lazymc during planning. The server
configuration sets `EULA=TRUE`, so review the [Minecraft EULA](https://www.minecraft.net/eula)
before deploying.

```sh
aws sso login --profile minecraft-plan
terraform -chdir=infra validate
AWS_PROFILE=minecraft-plan terraform -chdir=infra plan -out=deploy.tfplan
```

Review the proposed changes, then apply the saved plan:

```sh
aws sso login --profile minecraft-apply
AWS_PROFILE=minecraft-apply terraform -chdir=infra apply deploy.tfplan
```

Protect saved plans and backups like credentials. Delete stale plans.
If state goes missing, stop writers and check S3 version history before
following the `aws-foundation` recovery procedure.

If you left `manage_parent_ns_record` disabled, add the NS records shown in
the `minecraft_dns_delegation` output at your parent domain's DNS provider.
Once DNS resolves, join the server in Minecraft Java Edition using the
hostname shown in that output. If the server is still starting, reconnect
when it’s ready.

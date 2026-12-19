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

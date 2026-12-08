ecs_cluster
===========

An ECS cluster on EC2 hosts in an Auto Scaling group, with a capacity
provider, the hosts' security group and IAM role, and a CloudWatch log group
(`/ecs/cluster/<name>`) for the hosts' logs.

Each host runs the CloudWatch agent, which ships the ECS agent's logs
(`ecs-init.log`, `ecs-agent.log`, `audit.log`) and the system journal to the
cluster's log group, one stream per instance and file
(`<instance id>/journal`, `<instance id>/ecs-agent.log`, ...). Hosts are
reachable with SSM Session Manager (`AmazonSSMManagedInstanceCore`), and their
root volumes are encrypted.

Variables
---------

### General

| Variable             | Type          | Default    | Description                                                        |
|----------------------|---------------|------------|--------------------------------------------------------------------|
| `name`               | `string`      | -          | Cluster name                                                       |
| `vpc`                | `object`      | -          | `id`, `cidr_block`, `public_subnet_ids`, `private_subnet_ids`      |
| `tagging`            | `object`      | -          | `managed_by`, `production`                                         |
| `type`               | `string`      | `"public"` | `public` or `private`: which of the VPC's subnets the hosts go in  |
| `container_insights` | `bool`        | `false`    | Enable Container Insights on the cluster                           |
| `log_retention_days` | `number`      | `7`        | Retention of the cluster's log group, in days                      |
| `instance_tags`      | `map(string)` | `{}`       | Tags added to the hosts and their volumes (the provider's default tags don't reach instances an Auto Scaling group launches) |

### Hosts

| Variable            | Type     | Default                                                                  | Description                                                   |
|---------------------|----------|--------------------------------------------------------------------------|---------------------------------------------------------------|
| `instance_type`     | `string` | `"t3.small"`                                                             | Host instance type                                            |
| `image_parameter`   | `string` | `"/aws/service/ecs/optimized-ami/amazon-linux-2023/recommended/image_id"` | SSM parameter holding the hosts' image ID                     |
| `image_id`          | `string` | `null`                                                                   | Hosts' image ID. Overrides `image_parameter`                  |
| `initial_hosts`     | `number` | `1`                                                                      | Initial size of the Auto Scaling group                        |
| `min_hosts`         | `number` | `1`                                                                      | Minimum number of hosts                                       |
| `max_hosts`         | `number` | `2`                                                                      | Maximum number of hosts                                       |
| `assign_public_ips` | `bool`   | `null`                                                                   | Give the hosts public IP addresses                            |
| `key_pair`          | `string` | `null`                                                                   | Unused                                                        |
| `users`             | `list(object({ name = string, ssh = string }))` | `[]`              | Users added to the hosts, with sudo and the given SSH key     |
| `instance_refresh`  | `object({ min_healthy_percentage = optional(number, 100), max_healthy_percentage = optional(number, 200), instance_warmup = optional(number) })` | `null` | Replace the hosts with a rolling refresh whenever the launch template changes. `null` leaves running hosts alone |

The image comes from `image_parameter` each time Terraform runs, so a new
release of the image is a change to the launch template. With
`instance_refresh` set, the Auto Scaling group names the template's latest
version, and that change starts a rolling instance refresh: with the defaults,
each new host is launched before its old one is terminated, scale-in protected
hosts are replaced too, and a refresh whose new hosts fail rolls back. The
capacity provider's managed draining moves tasks off each old host first. The
refresh runs in AWS after the apply returns. Applying on a schedule keeps the
hosts on the current image.

The host start-up config assumes an ECS-optimized Amazon Linux image (root
device `/dev/xvda`, `dnf`/`yum` packages `amazon-cloudwatch-agent` and
`logrotate`). An `image_id` override should be one too.

### Access

| Variable         | Type   | Default | Description                                                                                    |
|------------------|--------|---------|------------------------------------------------------------------------------------------------|
| `ssh_access`     | `bool` | `true`  | Open port 22 on the hosts to `0.0.0.0/0`. `false` removes the rule                             |
| `require_imdsv2` | `bool` | `false` | Require IMDSv2 with a hop limit of 1, so containers can't reach the host's credentials. Tasks use their task roles |

The hosts' security group always accepts all traffic from inside the VPC.

### Scaling

| Variable           | Type     | Default | Description                                                                 |
|--------------------|----------|---------|-----------------------------------------------------------------------------|
| `auto_scale`       | `bool`   | `true`  | Scale the hosts with a capacity provider                                    |
| `min_scaling_step` | `number` | `1`     | Capacity provider's minimum scaling step (1-10000)                          |
| `max_scaling_step` | `number` | `3`     | Capacity provider's maximum scaling step (1-10000)                          |
| `target_capacity`  | `number` | `null`  | Capacity provider's target utilization, in percent (99 in production, else 100) |

### Host groups

| Variable      | Type | Default | Description |
|---------------|------|---------|-------------|
| `host_groups` | `map(object({ instance_type = string, min_hosts = optional(number, 0), max_hosts = optional(number, 1) }))` | `{}` | More host groups beside the main one, by key |

Each host group is its own Auto Scaling group (`<name>_<key>_ecs_hosts`) and
capacity provider (`<name>-<key>-capacity-provider`), launched from the main
launch template with the group's instance type, so it shares the image,
start-up config, role and security group. Only tasks and services started with
a group's capacity provider run on its hosts, so larger hosts can be kept for
heavier work while everything else stays on the main group. With `min_hosts`
0, the group has no hosts until such a task needs one, and scales back to none
once its hosts are empty. The capacity provider protects hosts running tasks
from scale-in, so only empty hosts are terminated. Host groups need
`auto_scale`.

```
  host_groups = {
    large = { instance_type = "t3.medium", max_hosts = 2 }
  }
```

### Unused

`shared_data` and `logging` are accepted but currently have no effect.

```
module "cluster" {
  source = "github.com/tfext/terraform-aws-ecs-cluster?ref=<tag>"

  name               = "my-cluster"
  vpc                = module.vpc_data
  tagging            = module.tagging
  ssh_access         = false
  require_imdsv2     = true
  container_insights = true
  instance_tags      = { env = "production" }
  log_retention_days = 90
}
```

Outputs
-------

| Output                   | Description                                               |
|--------------------------|-----------------------------------------------------------|
| `id`                     | Cluster ID                                                |
| `arn`                    | Cluster ARN                                               |
| `name`                   | Cluster name                                              |
| `capacity_provider_name` | Capacity provider name (`<name>-capacity-provider`), or `null` when `auto_scale` is false |
| `security_group_id`      | Hosts' security group                                     |
| `host_role_name`         | Hosts' IAM role name                                      |
| `autoscaling_group_name` | Hosts' Auto Scaling group name                            |
| `log_group_name`         | Cluster's log group name                                  |
| `autoscale_role_arn`     | Role for application auto scaling of the cluster's services |
| `host_group_capacity_provider_names` | Each host group's capacity provider name, by key |
| `host_group_autoscaling_group_names` | Each host group's Auto Scaling group name, by key |

Upgrading
---------

The capacity provider now sets `managed_draining = "ENABLED"`, AWS's default
for new capacity providers.

The default `image_parameter` moved from Amazon Linux 2 to Amazon Linux 2023,
and the launch template's root volume is now encrypted. Both change the launch
template, so hosts launched after the next apply use the new image; existing
hosts keep running until they're replaced. Set `image_parameter` to
`/aws/service/ecs/optimized-ami/amazon-linux-2/recommended/image_id` to stay on
Amazon Linux 2.

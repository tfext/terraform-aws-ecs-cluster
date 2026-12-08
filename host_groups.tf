# More host groups, each an Auto Scaling group with its own capacity provider. They launch from the
# main launch template with another instance type, so they share the image, start-up config, role
# and security group

resource "aws_autoscaling_group" "host_group" {
  for_each             = var.host_groups
  name                 = "${var.name}_${each.key}_ecs_hosts"
  min_size             = each.value.min_hosts
  max_size             = each.value.max_hosts
  vpc_zone_identifier  = var.type == "public" ? var.vpc.public_subnet_ids : var.vpc.private_subnet_ids
  termination_policies = ["OldestLaunchConfiguration", "OldestInstance"]

  # The capacity provider protects hosts running tasks, so scaling in only takes empty ones
  protect_from_scale_in = true

  mixed_instances_policy {
    launch_template {
      launch_template_specification {
        launch_template_id = aws_launch_template.ecs_host.id
        version            = var.instance_refresh == null ? "$Default" : aws_launch_template.ecs_host.latest_version
      }
      override {
        instance_type = each.value.instance_type
      }
    }
  }

  dynamic "instance_refresh" {
    for_each = var.instance_refresh == null ? [] : [var.instance_refresh]
    content {
      strategy = "Rolling"
      preferences {
        min_healthy_percentage       = instance_refresh.value.min_healthy_percentage
        max_healthy_percentage       = instance_refresh.value.max_healthy_percentage
        instance_warmup              = instance_refresh.value.instance_warmup
        scale_in_protected_instances = "Refresh"
        standby_instances            = "Terminate"
        skip_matching                = true
        auto_rollback                = true
      }
    }
  }

  lifecycle {
    create_before_destroy = true
    ignore_changes        = [desired_capacity]
  }

  tag {
    key                 = "AmazonECSManaged"
    value               = true
    propagate_at_launch = true
  }
}

resource "aws_ecs_capacity_provider" "host_group" {
  for_each = var.host_groups
  name     = "${var.name}-${each.key}-capacity-provider"

  auto_scaling_group_provider {
    auto_scaling_group_arn         = aws_autoscaling_group.host_group[each.key].arn
    managed_termination_protection = "ENABLED"
    managed_draining               = "ENABLED"

    managed_scaling {
      minimum_scaling_step_size = var.min_scaling_step
      maximum_scaling_step_size = var.max_scaling_step
      status                    = "ENABLED"
      target_capacity           = 100
    }
  }
}

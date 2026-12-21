# Managed Service for Kubernetes (Yandex Cloud) — иллюстрация требований к площадке инференса.
# Целевая площадка on-prem: namespace или сервер от платформенной команды (ADR-001, ADR-007).
#
# Пулы: CPU — Central Gateway, headless-инстансы Hermes для evals, staging;
# GPU (taint) — self-hosted LLM-сервис: основная зона держит stable и canary,
# резервная — stable для fallback_providers (см. Prod_C4_Deployment).
#
# Автомасштабируемая группа нод в Yandex Managed K8s может стоять только в одной зоне,
# поэтому группы создаются по одной на зону.

resource "yandex_kubernetes_cluster" "this" {
  name        = var.cluster_name
  description = "eai-migration-agent: CPU-пул (Gateway/evals/staging) + GPU-пул (self-hosted LLM)"
  network_id  = yandex_vpc_network.this.id

  master {
    version   = var.k8s_version
    public_ip = false

    # Региональный мастер требует трёх зон; отказ одной зоны не останавливает control plane.
    regional {
      region = "ru-central1"

      dynamic "location" {
        for_each = var.zones
        content {
          zone      = location.value
          subnet_id = yandex_vpc_subnet.this[location.value].id
        }
      }
    }
  }

  service_account_id      = yandex_iam_service_account.k8s_controlplane.id
  node_service_account_id = yandex_iam_service_account.k8s_node.id

  release_channel = "STABLE"

  kms_provider {
    key_id = yandex_kms_symmetric_key.k8s.id
  }

  labels = local.common_labels

  # Роли сервисных аккаунтов должны быть назначены до создания кластера
  # (документация провайдера, Example #3).
  depends_on = [
    yandex_resourcemanager_folder_iam_member.k8s_controlplane_edit,
    yandex_resourcemanager_folder_iam_member.k8s_node_container_registry_puller,
    yandex_resourcemanager_folder_iam_member.k8s_node_load_balancer_editor,
    yandex_resourcemanager_folder_iam_member.k8s_node_logging_writer,
    yandex_kms_symmetric_key_iam_binding.k8s_controlplane,
  ]
}

# CPU-пул: Central Gateway (ADR-003), Eval Harness (ADR-005), staging-канал. По группе на зону.
resource "yandex_kubernetes_node_group" "cpu" {
  for_each = toset(var.zones)

  cluster_id  = yandex_kubernetes_cluster.this.id
  name        = "cpu-${each.value}"
  description = "Central Gateway, headless Hermes для evals, staging"
  version     = var.k8s_version
  node_labels = { "eai.internal/pool" = "cpu" }
  labels      = local.common_labels

  instance_template {
    platform_id = var.cpu_node_group.platform_id

    resources {
      cores         = var.cpu_node_group.cores
      core_fraction = var.cpu_node_group.core_fraction
      memory        = var.cpu_node_group.memory
    }

    boot_disk {
      type = "network-ssd"
      size = var.cpu_node_group.disk_size
    }

    # Публичных адресов у нод нет: выход наружу через NAT-шлюз (network.tf).
    network_interface {
      subnet_ids = [yandex_vpc_subnet.this[each.value].id]
      nat        = false
    }

    scheduling_policy {
      preemptible = false
    }

    container_runtime {
      type = "containerd"
    }
  }

  allocation_policy {
    location {
      zone = each.value
    }
  }

  scale_policy {
    auto_scale {
      min     = var.cpu_node_group.min_per_zone
      max     = var.cpu_node_group.max_per_zone
      initial = var.cpu_node_group.min_per_zone
    }
  }
}

# GPU-пул: self-hosted LLM-сервис (ADR-001). Taint изолирует пул под инференс.
# Основная зона: stable и canary одновременно; резервная: stable для fallback_providers.
resource "yandex_kubernetes_node_group" "gpu" {
  for_each = local.gpu_zones

  cluster_id  = yandex_kubernetes_cluster.this.id
  name        = "gpu-llm-${each.key}"
  description = "Self-hosted LLM-сервис (ADR-001), зона ${each.key}"
  version     = var.k8s_version
  node_labels = {
    "eai.internal/pool"     = "gpu"
    "eai.internal/workload" = "llm-inference"
    "eai.internal/llm-zone" = each.key
  }
  node_taints = ["eai.internal/workload=llm-inference:NoSchedule"]
  labels      = local.common_labels

  instance_template {
    platform_id = var.gpu_node_group.platform_id

    resources {
      cores         = var.gpu_node_group.cores
      core_fraction = var.gpu_node_group.core_fraction
      memory        = var.gpu_node_group.memory
      gpus          = var.gpu_node_group.gpus
    }

    boot_disk {
      type = "network-ssd"
      size = var.gpu_node_group.disk_size
    }

    gpu_settings {
      gpu_environment = "runc_drivers_cuda"
    }

    network_interface {
      subnet_ids = [yandex_vpc_subnet.this[each.value.zone].id]
      nat        = false
    }

    scheduling_policy {
      preemptible = false
    }

    container_runtime {
      type = "containerd"
    }
  }

  allocation_policy {
    location {
      zone = each.value.zone
    }
  }

  scale_policy {
    auto_scale {
      min     = each.value.min
      max     = var.gpu_node_group.max_per_zone
      initial = each.value.min
    }
  }
}

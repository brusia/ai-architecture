variable "yc_token" {
  description = "IAM-токен. Для plan достаточно непустого значения (dummy); для apply — настоящий токен или сервисный ключ."
  type        = string
  default     = "dummy"
  sensitive   = true
}

variable "yc_cloud_id" {
  type    = string
  default = "dummy"
}

variable "yc_folder_id" {
  type    = string
  default = "dummy"
}

variable "yc_zone" {
  type    = string
  default = "ru-central1-a"
}

variable "storage_access_key" {
  description = "Статический ключ для S3-операций с бакетами (только apply)."
  type        = string
  default     = "dummy"
  sensitive   = true
}

variable "storage_secret_key" {
  description = "Секретная часть статического ключа (только apply)."
  type        = string
  default     = "dummy"
  sensitive   = true
}

variable "bucket_prefix" {
  description = "Префикс имён бакетов; полное имя: <prefix>-<назначение>."
  type        = string
  default     = "eai-prod"
}

variable "project" {
  type    = string
  default = "eai-migration-agent"
}

variable "environment" {
  type    = string
  default = "prod"
}

variable "tags" {
  description = "Дополнительные метки на все ресурсы."
  type        = map(string)
  default     = {}
}

variable "eval_runs_retention_days" {
  description = "Срок жизни результатов прогонов evals (runs/...): результаты прогонов веток не копятся вечно."
  type        = number
  default     = 30
}

variable "network_name" {
  type    = string
  default = "eai-prod-network"
}

variable "network_cidr" {
  type    = string
  default = "10.20.0.0/16"
}

variable "zones" {
  description = "Зоны доступности; под каждую создаётся подсеть и CPU-группа нод. Региональный мастер требует трёх зон."
  type        = list(string)
  default     = ["ru-central1-a", "ru-central1-b", "ru-central1-d"]

  validation {
    condition     = length(var.zones) == 3
    error_message = "Региональному мастеру Managed K8s нужны ровно три зоны."
  }
}

variable "cluster_name" {
  type    = string
  default = "eai-prod"
}

variable "k8s_version" {
  type    = string
  default = "1.30"
}

variable "cpu_node_group" {
  description = "CPU-пул: Central Gateway, headless-инстансы Hermes для evals, staging (см. Prod_C4_Deployment). Одна группа на зону."
  type = object({
    platform_id   = string
    cores         = number
    core_fraction = number
    memory        = number
    disk_size     = number
    min_per_zone  = number
    max_per_zone  = number
  })
  default = {
    platform_id   = "standard-v3"
    cores         = 8
    core_fraction = 100
    memory        = 32
    disk_size     = 64
    min_per_zone  = 1
    max_per_zone  = 4
  }
}

variable "gpu_node_group" {
  description = <<-EOT
    GPU-пул под self-hosted LLM-сервис (ADR-001), taint на llm-inference.
    Минимум нод: основная зона держит stable и canary одновременно (min_primary >= 2),
    резервная — stable для fallback_providers (min_reserve >= 1). Расчёт — ADR-007, Capacity Planning.
  EOT
  type = object({
    platform_id   = string
    cores         = number
    core_fraction = number
    memory        = number
    gpus          = number
    disk_size     = number
    min_primary   = number
    min_reserve   = number
    max_per_zone  = number
  })
  default = {
    platform_id   = "gpu-standard-v3"
    cores         = 12
    core_fraction = 100
    memory        = 96
    gpus          = 1
    disk_size     = 100
    min_primary   = 2
    min_reserve   = 1
    max_per_zone  = 4
  }

  validation {
    condition     = var.gpu_node_group.min_primary >= 2 && var.gpu_node_group.min_reserve >= 1
    error_message = "Основной зоне нужно не меньше двух GPU-нод (stable + canary), резервной — не меньше одной."
  }
}

variable "kubernetes_host" {
  type    = string
  default = "https://kubernetes.default.svc:443"
}

variable "kubernetes_token" {
  type      = string
  default   = "dummy"
  sensitive = true
}

variable "kubernetes_ca_cert" {
  type      = string
  default   = ""
  sensitive = true
}

variable "manage_k8s_resources" {
  description = "Создавать ли namespace'ы через kubernetes-провайдер. Выключено по умолчанию, чтобы офлайн-plan не требовал живого кластера."
  type        = bool
  default     = false
}

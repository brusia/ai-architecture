locals {
  common_labels = merge(var.tags, {
    project     = var.project
    environment = var.environment
    managed_by  = "terraform"
  })

  # Назначения бакетов и обоснования — в docs/hometasks/07/iac-cicd-canary.md (раздел 1).
  # Релизы профиля — git-теги дистрибуции + пакеты в существующем registry, веса LLM — в существующем
  # LakeFS; под них бакеты не поднимаются.
  buckets = {
    evals = "${var.bucket_prefix}-evals" # эталонные репозитории, набор атак, результаты прогонов (ADR-004)
  }

  subnet_cidrs = { for i, zone in var.zones : zone => cidrsubnet(var.network_cidr, 8, i + 1) }

  # GPU-зоны LLM-сервиса: основная (stable + canary) и резервная (stable для fallback_providers).
  gpu_zones = {
    primary = { zone = var.zones[0], min = var.gpu_node_group.min_primary }
    reserve = { zone = var.zones[1], min = var.gpu_node_group.min_reserve }
  }

  # Наблюдаемость — существующий стек компании (ADR-004), отдельный namespace под него не создаётся.
  k8s_namespaces = toset(["gateway", "llm-inference", "evals", "staging"])
}

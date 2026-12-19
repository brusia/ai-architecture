output "buckets" {
  description = "Бакеты Object Storage: evals (эталонные наборы и прогоны Eval Harness, ADR-004)."
  value       = { for k, b in yandex_storage_bucket.this : k => b.bucket }
}

output "kubernetes_cluster" {
  description = "Managed K8s (CPU-пул Gateway/evals/staging + GPU-пул LLM, ADR-001)."
  value = {
    id   = yandex_kubernetes_cluster.this.id
    name = yandex_kubernetes_cluster.this.name
  }
}

output "node_groups" {
  description = "Группы нод: cpu по зонам — Central Gateway/evals/staging; gpu — self-hosted LLM (primary: stable + canary, reserve: stable)."
  value = {
    cpu = { for z, g in yandex_kubernetes_node_group.cpu : z => g.name }
    gpu = { for z, g in yandex_kubernetes_node_group.gpu : z => g.name }
  }
}

output "service_accounts" {
  description = "Сервисные аккаунты контура (права — iam.tf)."
  value = {
    evals_runner     = yandex_iam_service_account.evals_runner.name
    k8s_controlplane = yandex_iam_service_account.k8s_controlplane.name
    k8s_node         = yandex_iam_service_account.k8s_node.name
  }
}

# В реальном контуре значения переносятся в Vault (ADR-005), а не в outputs.
output "s3_access_keys" {
  description = "Access key части статических ключей S3 (sensitive)."
  value       = { for k, v in yandex_iam_service_account_static_access_key.s3 : k => v.access_key }
  sensitive   = true
}

output "s3_secret_keys" {
  description = "Secret key части статических ключей S3 (sensitive)."
  value       = { for k, v in yandex_iam_service_account_static_access_key.s3 : k => v.secret_key }
  sensitive   = true
}

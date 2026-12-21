# Сервисные аккаунты и минимально необходимые права. Доступ к Object Storage —
# ролью на конкретный бакет; служебным аккаунтам Managed K8s — роли на folder,
# как требует сервис. Статические ключи S3 в реальном контуре переносятся в Vault (ADR-005),
# здесь они создаются ради полноты скетча (apply не выполняется).
#
# Central Gateway и LLM-сервис облачных прав на хранилище не получают:
# Gateway работает с git-тегами и registry, LLM-сервис читает веса из
# существующего LakeFS по ключу из Vault.

resource "yandex_iam_service_account" "evals_runner" {
  name        = "${var.cluster_name}-evals-runner"
  description = "Eval Harness: headless-инстансы Hermes на staging, запись результатов прогонов"
  labels      = local.common_labels
}

resource "yandex_iam_service_account" "k8s_controlplane" {
  name        = "${var.cluster_name}-k8s-controlplane"
  description = "Managed K8s: control plane (провижининг ресурсов Compute/VPC)"
  labels      = local.common_labels
}

resource "yandex_iam_service_account" "k8s_node" {
  name        = "${var.cluster_name}-k8s-node"
  description = "Managed K8s: worker nodes (registry, LB, логи); публичных IP у нод нет"
  labels      = local.common_labels
}

# Права на бакет evals, а не на весь folder: Eval Harness не видит других бакетов.
resource "yandex_storage_bucket_iam_binding" "evals_editor" {
  bucket  = yandex_storage_bucket.this["evals"].bucket
  role    = "storage.editor"
  members = ["serviceAccount:${yandex_iam_service_account.evals_runner.id}"]
}

# Права для Managed K8s. Control plane требует роль edit на folder
# (документация провайдера, yandex_kubernetes_cluster).
resource "yandex_resourcemanager_folder_iam_member" "k8s_controlplane_edit" {
  folder_id = var.yc_folder_id
  role      = "edit"
  member    = "serviceAccount:${yandex_iam_service_account.k8s_controlplane.id}"
}

resource "yandex_resourcemanager_folder_iam_member" "k8s_node_container_registry_puller" {
  folder_id = var.yc_folder_id
  role      = "container-registry.images.puller"
  member    = "serviceAccount:${yandex_iam_service_account.k8s_node.id}"
}

resource "yandex_resourcemanager_folder_iam_member" "k8s_node_load_balancer_editor" {
  folder_id = var.yc_folder_id
  role      = "load-balancer.editor"
  member    = "serviceAccount:${yandex_iam_service_account.k8s_node.id}"
}

resource "yandex_resourcemanager_folder_iam_member" "k8s_node_logging_writer" {
  folder_id = var.yc_folder_id
  role      = "logging.writer"
  member    = "serviceAccount:${yandex_iam_service_account.k8s_node.id}"
}

# KMS: отдельный ключ под SSE бакета и под шифрование секретов кластера.
resource "yandex_kms_symmetric_key" "storage" {
  name              = "${var.cluster_name}-storage-encryption"
  description       = "SSE для бакета Object Storage (evals)"
  default_algorithm = "AES_256"
  rotation_period   = "8760h"
  labels            = local.common_labels
}

resource "yandex_kms_symmetric_key" "k8s" {
  name              = "${var.cluster_name}-k8s-encryption"
  description       = "Шифрование секретов кластера (kms_provider)"
  default_algorithm = "AES_256"
  rotation_period   = "8760h"
  labels            = local.common_labels
}

resource "yandex_kms_symmetric_key_iam_binding" "storage_clients" {
  symmetric_key_id = yandex_kms_symmetric_key.storage.id
  role             = "kms.keys.encrypterDecrypter"
  members          = ["serviceAccount:${yandex_iam_service_account.evals_runner.id}"]
}

# kms_provider: control plane шифрует секреты etcd этим ключом.
resource "yandex_kms_symmetric_key_iam_binding" "k8s_controlplane" {
  symmetric_key_id = yandex_kms_symmetric_key.k8s.id
  role             = "kms.keys.encrypterDecrypter"
  members          = ["serviceAccount:${yandex_iam_service_account.k8s_controlplane.id}"]
}

# Статический ключ S3 для Eval Harness. В реальном контуре — выгрузить в Vault
# (ADR-005) и не хранить в state.
resource "yandex_iam_service_account_static_access_key" "s3" {
  for_each = {
    evals_runner = yandex_iam_service_account.evals_runner.id
  }

  service_account_id = each.value
  description        = "S3 static key: ${each.key}"
}

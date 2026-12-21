terraform {
  required_version = ">= 1.6"

  required_providers {
    yandex = {
      source  = "yandex-cloud/yandex"
      version = ">= 0.130, < 1.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.30"
    }
  }
}

# Иллюстрация требований к площадке инференса (ADR-007). Целевая площадка on-prem
# (ADR-001): namespace или сервер от платформенной команды. Yandex Cloud выбран ради
# проверяемого синтаксиса: apply не выполняется, цель — `terraform fmt`, `validate` и `plan`.
#
# Yandex Cloud: для plan новых ресурсов API-вызовов нет, поэтому достаточно
# фиктивных значений:
#   YC_TOKEN=dummy YC_CLOUD_ID=dummy YC_FOLDER_ID=dummy terraform plan
# storage_access_key/storage_secret_key нужны только на apply (S3-операции
# с бакетами: versioning, SSE, флаги доступа).

provider "yandex" {
  cloud_id  = var.yc_cloud_id
  folder_id = var.yc_folder_id
  zone      = var.yc_zone
  token     = var.yc_token

  storage_access_key = var.storage_access_key
  storage_secret_key = var.storage_secret_key
}

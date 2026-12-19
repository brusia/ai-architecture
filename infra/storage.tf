# Бакеты Object Storage. Назначения и обоснования —
# docs/hometasks/07/iac-cicd-canary.md (раздел 1).
# Versioning/SSE/флаги доступа управляются от имени IAM-токена провайдера;
# статические ключи (storage_access_key/secret_key) используются только на apply.

resource "yandex_storage_bucket" "this" {
  for_each  = local.buckets
  bucket    = each.value
  folder_id = var.yc_folder_id
  tags      = local.common_labels

  # Бакеты закрыты: приватный ACL по умолчанию + запрет анонимного доступа.
  # Доступ только у Eval Harness; рабочие станции инженеров в S3 не ходят.
  anonymous_access_flags {
    read        = false
    list        = false
    config_read = false
  }

  # Эталонный набор меняется после инцидентов: предыдущие версии нужны, чтобы
  # воспроизвести базовый прогон, по которому утверждались пороги (ADR-004).
  versioning {
    enabled = true
  }

  server_side_encryption_configuration {
    rule {
      apply_server_side_encryption_by_default {
        kms_master_key_id = yandex_kms_symmetric_key.storage.id
        sse_algorithm     = "aws:kms"
      }
    }
  }

  # Самоочистка только у результатов прогонов evals; эталонные наборы
  # (repos/, attacks/) не удаляются.
  dynamic "lifecycle_rule" {
    for_each = each.key == "evals" ? [1] : []
    content {
      id      = "expire-eval-runs"
      enabled = true
      filter {
        prefix = "runs/"
      }
      expiration {
        days = var.eval_runs_retention_days
      }
    }
  }
}

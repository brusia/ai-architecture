# infra/ — Terraform-иллюстрация требований к площадке (Hometask 7)

**Это иллюстрация, а не рабочая инфраструктура.** По [ADR-001](../docs/decisions/adr-001-llm-hosting.md)
LLM работает на серверах компании. По [ADR-007](../docs/decisions/adr-007-llm-inference-platform.md)
площадку инференса предоставляет платформенная команда: namespace в корпоративном Kubernetes или
выделенный GPU-сервер. Скетчи показывают средствами IaC, какими свойствами эта площадка должна обладать:
GPU-ноды под taint, основная и резервная зоны, место под stable и canary, приватная сеть, KMS.
Провайдер **Yandex Cloud** (`yandex-cloud/yandex`) выбран, чтобы конфигурацию можно было проверить
`validate` и `plan`. **`apply` не выполняется.**

Что разворачивается на самом деле:

- демо-стенд для сдачи проектной работы — локальный vLLM и стек наблюдаемости в docker compose, репозиторий
  `eai-migration-agent` (`infra/compose`);
- prod-манифесты движка и L7-роутера под namespace платформенной команды — там же (Helm, to-be).

Состав скетчей: Managed K8s (Central Gateway, staging, headless Hermes для E2E, self-hosted LLM), бакет
Eval Harness, сервисные аккаунты и KMS. Релизы профиля живут в git и существующем registry, веса LLM —
в существующем LakeFS, рабочими станциями инженеров Terraform не управляет.

## Верификация

```bash
cd infra
terraform init -upgrade   # скачивает провайдеров (нужна сеть)
terraform fmt -check      # форматирование
terraform validate        # синтаксис и типы
YC_TOKEN=dummy YC_CLOUD_ID=dummy YC_FOLDER_ID=dummy terraform plan
```

Почему plan проходит без настоящих креденшелов:

- для новых ресурсов plan не делает API-вызовов; провайдеру достаточно непустых
  `YC_TOKEN`/`YC_CLOUD_ID`/`YC_FOLDER_ID` (в конфиге по умолчанию стоят `dummy`);
- data source'ов с обращениями к API нет;
- `storage_access_key`/`storage_secret_key` нужны только на apply (S3-операции
  с бакетами: versioning, SSE, флаги доступа) — в конфиге тоже `dummy`;
- ресурсы `kubernetes_namespace` выключены фичефлагом (`manage_k8s_resources=false`),
  чтобы plan не требовал живого кластера. Против реального кластера:

```bash
terraform plan -var=manage_k8s_resources=true \
  -var=kubernetes_host=<endpoint> -var=kubernetes_ca_cert=<PEM>
```

`validate` и `plan` не проверяют ограничения облака, которые срабатывают только на `apply`.
Известные ограничения учтены в конфигурации:

- автомасштабируемая группа нод Managed K8s может стоять только в одной зоне, поэтому группы
  создаются по одной на зону;
- региональному мастеру нужны три зоны (`validation` в `variables.tf`).

## Решения

- **Зоны.** Три подсети и региональный мастер. CPU-группы стоят по одной в каждой зоне. GPU-группы:
  `primary` (минимум 2 ноды, stable и canary одновременно) и `reserve` (минимум 1 нода, stable для
  `fallback_providers`).
- **Сеть.** У нод нет публичных адресов: исходящий трафик идёт через NAT-шлюз и таблицу маршрутов.
- **Права.** Eval Harness получает `storage.editor` только на бакет `evals`. Служебные аккаунты
  Managed K8s получают роли на folder, как требует сервис: `edit` для control plane, puller,
  `load-balancer.editor` и `logging.writer` для нод. KMS-ключи отдельные: под SSE бакета и под
  шифрование секретов кластера. Статический ключ S3 создаётся ради полноты скетча; в реальном
  контуре его значение хранится в Vault (ADR-005), а не в state.
- **Staging** в иллюстрации делит кластер с prod и отделён namespace'ом. На площадке платформенной
  команды это отдельный namespace с собственными квотами.

Обоснования ресурсов и связь с ADR и архитектурой — в
[документе задания](../docs/hometasks/07/iac-cicd-canary.md).

## Результаты верификации

Terraform v1.17.1, провайдер `yandex-cloud/yandex` 0.245.0:

- `terraform fmt -check` — без замечаний;
- `terraform validate` — Success;
- `YC_TOKEN=dummy YC_CLOUD_ID=dummy YC_FOLDER_ID=dummy terraform plan` —
  **26 ресурсов к созданию, 0 ошибок**, без warning'ов и обращений к облаку:
  1 бакет и его IAM-биндинг, 3 сервисных аккаунта, 4 роли на folder, 1 статический ключ S3,
  2 KMS-ключа и 2 биндинга, сеть, NAT-шлюз, таблица маршрутов и 3 подсети,
  кластер, 3 CPU-группы и 2 GPU-группы нод.

`kubernetes_namespace` за фичефлагом в plan не входит; его план — отдельно, против
живого кластера. Lock-файл `.terraform.lock.hcl` рекомендован к коммиту;
`.terraform/` и state-файлы — в `.gitignore`.

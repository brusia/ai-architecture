# Архитектура системы (Production): агент интеграции библиотеки миграции на Hermes

Целевая (to-be) production-архитектура. Раннер — **Hermes Agent**: один и тот же профиль `eai-migration-agent`
(Profile Distribution) у DS- и MLOps-инженера. Наш код — только плагин **`gate_plugin`** на хуках Hermes. Skills
раздаются через **Central Gateway**, источник истины — git. Модель — self-hosted LLM-сервис.

Ключевой инвариант: **код проектов и промпты не покидают периметр**. Инференс идёт на self-hosted LLM, memory и
сессии остаются на машине инженера, в Central Gateway уходят только версия профиля и обезличенные счётчики.

Источник истины по структуре — [`../workspace.dsl`](../workspace.dsl); решения — в
[ADR-001](../../decisions/adr-001-llm-hosting.md), [ADR-002](../../decisions/adr-002-data-pipeline-for-agent-experience.md),
[ADR-003](../../decisions/adr-003-hybrid-skill-distribution-gateway.md),
[ADR-004](../../decisions/adr-004-quality-assurance-security-observability.md) и
[ADR-005](../../decisions/adr-005-existing-components.md). Этот документ связывает их и не повторяет целиком.

> Диаграммы C1–C4 ведутся в Structurizr DSL, ниже указаны имена view. Отрендерить:
> `structurizr export -workspace workspace.dsl -format mermaid` или открыть онлайн на
> [structurizr.com/dsl](https://structurizr.com/dsl).

## C1. System Context Diagram

View `Prod_C1_Context`: с кем и с чем взаимодействует система в целом.

---

## C2. Container Diagram

View `Prod_C2_Container`.

| Контейнер | Где работает | Роль |
|---|---|---|
| Hermes AIAgent (`hermes_agent`) | Рабочая станция инженера | Готовый ReAct-раннер: диалог, инструменты, skills, сессии, субагенты |
| Migration Gate Plugin (`gate_plugin`) | В процессе Hermes | Наш код: блокирующий GATE, проверка допусков, защитные хуки, телеметрия |
| eai-migration-agent Distribution (`skills_distribution`) | Git-хостинг команды | Источник истины: `SOUL.md`, `config.yaml`, skills 14 фаз, версия `gate_plugin` |
| Central Gateway (`gateway`) | On-prem, CPU-пул | Манифест версий, учёт внедрения, статистика skills, запрос на rollback |
| Сервис LLM (`hermes_llm`) | On-prem, GPU-пул | OpenAI-compatible `/v1`, доступ по личному ключу, алиас модели со stable и canary |

«Тяжёлые» шаги (конвертация, кросс-платформенные тесты) выполняют существующие ClearML и GitLab CI.

**Отличия от MVP:**

| Аспект | MVP (Qwen Code) | Production (Hermes) |
|--------|-----------------|---------------------|
| Раннер | Qwen Code CLI, локально | Hermes AIAgent, локально; профиль раздаётся централизованно |
| Протокол | чтение phase-файлов библиотеки | project-skills с поэтапной подгрузкой (progressive disclosure) |
| Накопление опыта | нет | находка → `SKILL.md` → PR с двойным approve → релиз через Gateway |
| GATE и допуски | дисциплина на уровне промпта | код `gate_plugin`: блокирующий GATE, Tolerance Judge |
| LLM | локальная LLM инженера | общий self-hosted сервис, резервный инстанс через Fallback Providers |
| Наблюдаемость | нет | Prometheus, Grafana, Loki, Tempo, Alertmanager |
| Безопасность | ключ в конфиге | личные ключи, OIDC, Vault, RBAC, Command Policy, Context Guard |

Векторной базы нет ни в одном из вариантов (ADR-002).

---

## C3. Component Diagram — «внутри AI Service»

### Hermes AIAgent — встроенные компоненты (view `Prod_C3_Component_HermesAgent`)

- **Agent Loop** — универсальный ReAct-цикл; о фазах и GATE ничего не знает.
- **Skills** — `skills_list()` → `skill_view(name)`: в контекст попадает только skill текущей фазы.
- **Built-in Memory** — короткие заметки `MEMORY.md` и `USER.md`, только локально, без числовых оценок уверенности.
- **delegate_task** — субагент с изолированным контекстом (экспорт, тесты, сравнение), возвращает строгий JSON.
- **Инструмент терминала** — команды с подтверждением опасных.
- **Fallback Providers** — переключение на резервный инстанс при 429, 5xx, 401, 403; своего LLM-роутера в агенте нет.

### Migration Gate Plugin — наш код (view `Prod_C3_Component_GatePlugin`)

- **`migration_gate`** — GATE, который проходит только с явным ответом инженера.
- **Tolerance Judge** — сравнение diff с допуском в коде, а не в LLM.
- **Command Policy** (`pre_tool_call`), **Context Guard** (`transform_*`), **API Check** (`pre_verify`),
  **Token Budget**, **Telemetry Exporter** — см. ADR-004 и view `Prod_Guarded_Tool_Call`.
- **State Writer** — пишет `deploy/state/<model>.md` при подтверждении GATE.

### Central Gateway (view `Prod_C3_Component_Gateway`)

Release Manifest Service, Adoption Tracker, Skill Analytics Aggregator, Rollback Trigger (ADR-003). Состояния
«активная версия» Gateway не хранит: содержимое определяет git.

### Откуда агент берёт контекст

1. **Протокол** — skill текущей фазы; версионируется вместе с дистрибуцией, одинаков для всех.
2. **Контракты API** — METADATA пакета `migration`, детерминированно.
3. **Код и состояние миграции** — чтение репозитория модели и `deploy/state/<model>.md` через инструменты.
4. **Опыт команды** — те же skills: проверенные находки попадают в них через PR.

### Контроль переходов между фазами

Hermes — ReAct-цикл, а не граф состояний, поэтому порядок задаёт код плагина, а не только текст `SKILL.md`:

- `confirm_gate` принимает только **следующий по порядку** GATE: запрос на другой GATE блокирует хук `pre_tool_call`;
- GATE засчитывается только при записанном ответе человека; автоподтверждение (`--yolo`,
  `approvals.mode: off`) не проходит;
- источник истины — журнал плагина вне репозитория. Таблица GATE в `deploy/state/<model>.md` восстанавливается из
  него, `git push` с расхождением блокируется.

Граница гарантии: в коде проверяется порядок **GATE**. Контрольные точки без GATE и запрет начинать работу
следующей фазы до подтверждения текущей заданы инструкциями skill и `SOUL.md`; такая работа не засчитывается, пока
инженер не подтвердит пропущенный GATE. Реализация — репозиторий `eai-migration-agent`, `gate_tool.py` и
`ledger.py` (инструмент там называется `phase_gate`), тест `test_gates_in_order`.

---

## C4. Deployment Diagram

View `Prod_C4_Deployment` и `Prod_C4_Deployment_Staging`; требования к площадке — [`infra/`](../../../infra/README.md).
Учебный сценарий 10 000 RPS в эту архитектуру не входит: [Hometask 8](../../hometasks/08/high-load.md).

---

## Sequence Diagram 1 — «Инженер запрашивает рекомендацию»

Тот же доменный сценарий, что в MVP (фазы 2–3 протокола). Решение всегда принимает инженер: автоматического
применения skills нет.

```mermaid
sequenceDiagram
    autonumber
    actor Eng as DS-инженер
    participant Agent as Hermes AIAgent
    participant Skills as Skills (локальный профиль)
    participant Plugin as gate_plugin
    participant LLM as Сервис LLM
    participant Repo as Репозиторий модели
    participant Obs as Observability

    Eng->>Agent: «Как разрезать модель / переписать эту операцию?»
    Agent->>Plugin: migration_gate(status)
    Plugin-->>Agent: Статусы GATE, следующий GATE
    Agent->>Skills: skill_view(текущая фаза)
    Skills-->>Agent: Инструкции фазы и опыт команды
    Agent->>Plugin: Чтение кода: pre_tool_call (Command Policy)
    Plugin-->>Agent: Разрешено
    Agent->>Repo: read (модель, deploy/state/<model>.md)
    Repo-->>Agent: Исходники и состояние
    Agent->>Plugin: Результат инструмента (Context Guard)
    Plugin-->>Agent: Без секретов, недоверенный контент размечен
    Agent->>LLM: POST /v1/chat/completions (алиас модели, личный ключ)
    opt 429, 5xx, 401 или 403
        Agent->>LLM: Повтор на резервный инстанс (Fallback Providers)
    end
    LLM-->>Agent: Рекомендация и вопросы
    Agent-->>Eng: Предложение и вопросы
    Eng->>Agent: Выбранный вариант
    Agent->>Repo: Правки в deploy/ (каждый вызов проходит Command Policy)
    Agent->>Plugin: Завершение хода: pre_verify (API Check)
    Plugin-->>Agent: Вызовы migration есть в контрактах
    Agent->>Plugin: migration_gate(confirm_gate)
    Plugin->>Eng: 🚦 GATE: подтвердить результат фазы?
    alt Подтверждено
        Eng-->>Plugin: Да
        Plugin->>Repo: GATE ✅ в deploy/state/<model>.md
        Plugin-->>Agent: Следующий GATE
        Agent->>Repo: git commit (migrate-<model>)
    else Отклонено
        Eng-->>Plugin: Нет
        Plugin-->>Agent: GATE не пройден, остаёмся в фазе
    end
    Plugin->>Obs: Метрики и трейс (без тел промптов и кода)
```

---

## Sequence Diagram 2 — от находки инженера до команды

Опыт распространяется через ревью и релиз, а не фоновой синхронизацией. Подробнее — view `Prod_Skill_Sharing`,
`Prod_Memory_Handling`, `Prod_Profile_Delivery`, `Prod_Release_Rollback_Flow`.

```mermaid
sequenceDiagram
    autonumber
    actor Eng as Инженер
    participant Git as skills_distribution (git)
    actor Rev as Skills Owner и MLOps Reviewer
    participant CI as GitLab CI и Eval Harness
    participant GW as Central Gateway
    participant Agent as Hermes AIAgent (у команды)
    actor Ops as DevOps

    Eng->>Git: PR: находка, вручную оформленная как SKILL.md
    Git->>CI: Обязательный eval-прогон
    CI-->>Git: Метрики не ниже порога
    Rev->>Git: Двойной approve, merge
    Git->>CI: Сборка, staging, E2E, git-тег
    CI->>GW: Манифест версии (сначала канал pilot)
    Agent->>GW: hermes profile update: GET /distribution/latest
    GW-->>Agent: Манифест: skills и версии пакетов
    Agent->>GW: Обезличенный чекин версии и счётчики успехов по skills
    Note right of Agent: Код, диалоги, memory и артефакты не отправляются

    opt «Отравленный» skill
        Rev->>GW: Skills Owner: rollback(version), запись в аудит
        GW->>Ops: Уведомление
        Ops->>Git: git revert и новый тег
        Git->>CI: Обычный релиз
    end
```

---

## Наблюдаемость, алертинг и SLO

Метрики, дашборд, алерты и порядок утверждения порогов описаны в
[ADR-004](../../decisions/adr-004-quality-assurance-security-observability.md), раздел 3; метрики canary — в
[Hometask 7](../../hometasks/07/iac-cicd-canary.md), раздел 4.2. Источники: `gate_telemetry`, Central Gateway,
LLM-сервис и GPU-узлы.

Числовые SLO по задержке пока не зафиксированы: по ADR-004 их задают по данным пилота. Инварианты (нет утечки
секретов, нет обхода GATE) действуют сразу и блокируют релиз.

---

## Безопасность

- **Доступ к LLM** — личный ключ с атрибутами роли и команды; отзывается при уходе инженера (ADR-005).
- **Central Gateway API** — аутентификация через IdP (OIDC); `rollback` доступен только роли Skills Owner и пишется в аудит.
- **Разделение ролей** (ADR-003):

  | Роль | Что может |
  |---|---|
  | DS- / MLOps-инженер | Вести миграцию, подтверждать GATE, открывать PR со skill, обновлять профиль |
  | Skills Owner | Ревью каждого PR, решение о `rollback`, эталонный набор и пороги |
  | MLOps Reviewer | Ревью каждого PR наравне со Skills Owner |
  | DevOps | Инфраструктура Gateway и CI, техническое выполнение отката |
  | Тимлид | Дашборды и алерты |

- **Секреты** — в Vault; личный ключ хранится в локальном профиле и в дистрибуцию не попадает.
- **Действия агента** — ограничены Command Policy, изолированным окружением терминала и GATE (ADR-004).
- **Приватность** — код, диалоги, memory и артефакты не отправляются в Central Gateway. Промпты уходят только в
  self-hosted LLM внутри периметра.

---

## API Spec

См. [`openapi.yaml`](openapi.yaml). Сетевые контракты:

1. **LLM** (`/v1/chat/completions`) — OpenAI-compatible вызов Hermes → self-hosted LLM.
2. **Distribution** (`/distribution/*`) — Hermes → Central Gateway: манифест, чекин версии, статистика skills;
   Skills Owner → Central Gateway: запрос на rollback.
3. **Ops** (`/healthz`, `/readyz`, `/metrics`) — пробы и метрики Central Gateway.

ADR-003 фиксирует пути манифеста (`GET /distribution/latest`, `GET /distribution/{version}/manifest.json`).
Для чекина, статистики и rollback ADR-003 задаёт только операции и состав данных, поэтому их пути в спецификации — проектные.

Доменная логика (skills, GATE, допуски) — внутренние инструменты процесса Hermes, HTTP-эндпоинтов у неё нет.

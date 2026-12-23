# Архитектура системы: агент интеграции библиотеки миграции

Текущая (as-is) архитектура: агентный copilot для интеграции библиотеки `migration` в
репозитории DS-команд. Раннером выступает **CLI-агент Qwen Code**, всё работает локально у
инженера; контекст собирается прямым чтением файлов (без RAG/Vector DB), состояние процесса —
в `deploy/state/<model>.md` (по файлу на модель), история — в git.

## C2. Container Diagram

Контейнеры (в терминах C4) текущей системы. Всё работает **локально у инженера**.

> Диаграмма ведётся в Structurizr DSL: [`../workspace.dsl`](../workspace.dsl), view `MVP_C2_Container`
> (а также `MVP_C1_Context`). Отрендерить: `structurizr export -workspace workspace.dsl -format mermaid`
> или открыть онлайн на [structurizr.com/dsl](https://structurizr.com/dsl).

**Соответствие примеру из задания:**

| Пример из задания | В нашей системе |
|-------------------|-----------------|
| Frontend | CLI-агент Qwen Code (терминал инженера) |
| Backend | Агентный раннер Qwen Code (оркестрация цикла) — отдельного backend-сервиса нет |
| AI Service | Qwen Code + Локальная LLM (см. C3) |
| Vector DB | **нет** — контекст собирается чтением файлов, без RAG |
| SQL DB | **нет** — состояние в `deploy/state/<model>.md`, история в git |

---

## C3. Component Diagram — «внутри AI Service»

«AI Service» = **Qwen Code (агентный раннер) + Локальная LLM**. Показаны реальные внутренние
части агента.

> Диаграмма ведётся в Structurizr DSL: [`../workspace.dsl`](../workspace.dsl), view `MVP_C3_Component_AIService`.
> Отрендерить: `structurizr export -workspace workspace.dsl -format mermaid` или открыть онлайн на [structurizr.com/dsl](https://structurizr.com/dsl).

**Чего из примера нет и почему:**

- **RAG Manager / Vector DB** — не реализовано: протокол компактен (навигатор + одна фаза за
  раз), контракты берутся из METADATA пакета детерминированно, поэтому векторный поиск
  избыточен. Роль «поставщика контекста» выполняет *Protocol / Guide Reader*.

---

## Sequence Diagram — «Инженер запрашивает рекомендацию»

Сценарий: инженер просит рекомендацию по непортируемой операции / схеме разреза модели
(фазы 2–3 протокола). Ключевой момент — рекомендация выдаётся, но **применяется только после
подтверждения GATE** инженером.

```mermaid
sequenceDiagram
    autonumber
    actor Eng as DS-инженер
    participant Agent as Agent Loop — Qwen Code
    participant Guide as Protocol Reader
    participant Tools as Tool Executor
    participant Repo as Репозиторий модели
    participant Prompt as Prompt Assembler
    participant LLM as Локальная LLM

    Eng->>Agent: «Как разрезать модель / переписать эту операцию?»
    Agent->>Guide: Загрузить текущую фазу + контракты (METADATA)
    Guide-->>Agent: Текст фазы, правила, схемы
    Agent->>Tools: Прочитать релевантный код модели
    Tools->>Repo: read (модель, слои, deploy/state/<model>.md)
    Repo-->>Tools: Исходники + текущее состояние
    Tools-->>Agent: Контекст репозитория
    Agent->>Prompt: Собрать промпт (фаза + кодстайл + контекст)
    Prompt-->>Agent: Готовый промпт
    Agent->>LLM: POST /v1/chat/completions
    LLM-->>Agent: Рекомендация (разрез/операции/код + вопросы)
    Agent-->>Eng: Предложение + уточняющие вопросы (🚦 GATE)
    alt Инженер подтверждает (✅)
        Eng->>Agent: Согласовано
        Agent->>Tools: Применить изменения в deploy/
        Tools->>Repo: write + git commit (migrate-<model>)
        Agent->>Repo: Обновить deploy/state/<model>.md (GATE ✅)
        Agent-->>Eng: Готово, перехожу к следующей фазе
    else Инженер правит направление
        Eng->>Agent: Замечания / другой разрез
        Agent->>Prompt: Пересобрать промпт с учётом правок
        Note over Agent,LLM: Цикл повторяется до согласия
    end
```

---

## API Spec

См. отдельный файл [`openapi.yaml`](openapi.yaml).

Спецификация описывает единственный сетевой контракт системы — `POST /v1/chat/completions`:
Qwen Code общается с «AI Service» (локальной LLM) по **OpenAI-compatible** протоколу. Отдельного
доменного эндпоинта для рекомендаций нет: сбор контекста, выбор фазы и промптинг агент выполняет
локально.

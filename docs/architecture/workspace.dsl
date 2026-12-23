workspace "Migration Copilot" "Агентный ассистент для интеграции библиотеки migration: MVP на Qwen Code и Production на Hermes Agent API (NousResearch)" {

    !identifiers hierarchical

    !docs docs

    model {
        // Разделитель имени группы для меню сайта (| не встречается в именах систем,
        // иначе «/» в названиях ломает дерево навигации)
        properties {
            "structurizr.groupSeparator" "|"
        }

        // ---------- Акторы ----------
        engineer = person "DS-инженер / инженер оптимизации" "Ведёт модельную часть миграции (фазы 0-11): окружение, экспорт, конвертация, тестирование, сравнение. Работает с ассистентом и подтверждает GATE. Создаёт скрипты развёртывания вместе с агентом. Делится находками обычным git PR (commit/push/PR), но не участвует в релизном цикле дистрибуции"
        mlops    = person "MLOps-инженер" "Продолжает миграцию с фазы CI-интеграции (12+): пайплайн ClearML, задачи CI, матрица сборки образов для развёртывания. Тот же ассистент, другой уровень ответственности. Принимает передачу работы от DS-инженера на GATE"
        lead     = person "Тимлид" "Смотрит дашборды и реагирует на алерты. Общее владение продуктом"

        // ---------- Роли ревью и релиза банка skills (гибридная топология) ----------
        skillsOwner = person "Skills Owner" "Экспертиза по ML и миграции. Проверяет содержание PR со skill вместе с MLOps Reviewer (двойной approve на каждый PR, а не только для фаз 0-11). Имеет узкое право rollback(version) через Gateway API с журналом аудита: «красная кнопка» при «отравленном» skill. Технический откат выполняет DevOps, доступа к инфраструктуре Gateway и CI у Skills Owner нет"
        mlopsReviewer = person "MLOps Reviewer" "Экспертиза по CI и развёртыванию (фазы 12+: пайплайн ClearML, матрица сборки). Проверяет содержание PR со skill вместе со Skills Owner. Двойной approve обязателен для каждого PR независимо от фазы, так как skill может затрагивать обе области"
        devops = person "DevOps (оператор Gateway)" "Владеет инфраструктурой Central Gateway и CI-пайплайном релизов дистрибуции: настраивает авто-релиз на merge, выполняет технический rollback (git revert и новый тег) по запросу Skills Owner, следит за внедрением и аналитикой. Не участвует в ревью содержания skills: это не его экспертиза"

        // ---------- Общие внешние системы и артефакты (переиспользуются MVP и Prod) ----------
        group "Common" {
            ci       = softwareSystem "ClearML pipeline + GitLab CI" "Единая связка конвейеров. ClearML: вычислительные ресурсы для конвертации (test-tools отправляет задачу на воркеры), оркестрация стадий (экспорт, конвертация, тесты, сравнение) и трекинг экспериментов. Пайплайн ClearML запускает GitLab CI, который параллельно собирает образы для развёртывания под целевые платформы (amd-cu12 / amd-cu13 / arm-cu13). Параллелизм по платформам живёт здесь, а не в агенте" {
                tags "External"
            }
            registry = softwareSystem "pypi-local / artifact storage" "Внутреннее хранилище артефактов: дистрибутив библиотеки migration (pip/uv), целевые артефакты модели (.onnx, .engine), а также собранные части профиля агента: пакет gate_plugin, закреплённая версия Hermes runtime и образы серверной части. Источник зависимостей и место публикации результатов миграции" {
                tags "External"
            }
            lakefs = softwareSystem "LakeFS" "Существующее версионируемое хранилище данных компании. Хранит квантованные веса текущей и кандидатных LLM, версия весов = commit. О весах знает только сервис LLM: инженер и профиль Hermes работают с алиасом модели через API и доступа к LakeFS не имеют" {
                tags "External"
            }
            obs = softwareSystem "Observability + Alerting" "Наблюдаемость всей платформы: метрики (Prometheus), дашборды (Grafana), логи (Loki), трейсы (Tempo) и алертинг (Alertmanager). Собирает телеметрию вызовов LLM, инструментов и GATE, оповещает о деградациях" {
                tags "External"
            }
            idp = softwareSystem "IdP + Vault" "Единый вход и управление секретами: SSO по OIDC, хранение токенов и ключей, ролевой доступ (RBAC) к командным ресурсам. Гарантирует, что синхронизация и доступ к сервисам аутентифицированы" {
                tags "External"
            }

            // Репозиторий модели: общий артефакт вне периметра агента
            repo = softwareSystem "Репозиторий модели" "Рабочая копия портируемой модели: код, каталоги deploy/ и recipe/, файл прогресса deploy/state/<model>.md (по файлу на модель). Каждая миграция ведётся в отдельной ветке migrate-<model>; агент читает и правит именно этот репозиторий" {
                tags "Repo"
            }

            // Библиотека migration: носитель протокола (зависимость)
            miglib = softwareSystem "Библиотека migration" "Носитель неизменного процесса миграции: навигатор AGENTS.md, пофазные инструкции (phase-файлы), JSON-схемы и API-контракты в METADATA. Определяет, что и в каком порядке делает агент, но не хранит накопленный опыт" {
                tags "Library"
            }

            // Eval Harness: сценарные тесты и тесты безопасности (ADR-004), запускаются в существующем CI
            evals = softwareSystem "Eval Harness" "Эталонный набор репозиториев (golden set), сценарии миграции и набор атак для проверки безопасности. Считает метрики качества (Task Success, API Faithfulness, Step Relevance и др.) и блокирует merge в skills_distribution при падении ниже порога. Запускается задачами существующего CI (ADR-005)" {
                tags "Repo"
            }
        }

        // =====================================================================
        //  MVP: Qwen Code, всё локально у инженера
        // =====================================================================
        mvp = softwareSystem "Migration Copilot: MVP (Qwen Code)" "Агентный CLI-ассистент, работающий полностью локально у инженера. Контекст собирается прямым чтением файлов протокола и репозитория, без векторного поиска и без накопления опыта между миграциями" {
            tags "MVP"

            // Контейнеры (всё локально у инженера)
            mvp_qwen = container "Qwen Code CLI" "Агент-раннер: ведёт диалог с инженером, читает протокол и код, вызывает LLM, правит файлы и делает коммиты после прохождения GATE" "CLI-агент для кода" {

                // Компоненты внутри агентного раннера (C3: внутри AI Service)
                mvp_loop  = component "Agent Loop (ReAct)" "Цикл «рассуждение, действие, наблюдение»; ведёт диалог, GATE и контрольные точки" "оркестратор"
                mvp_guide = component "Protocol / Guide Reader" "Загружает навигатор и только текущую фазу, берёт контракты из METADATA пакета (RAG без векторного поиска: прямое чтение)" "сборщик контекста"
                mvp_prompt = component "Prompt Assembler" "Собирает системный промпт и промпт задачи из фазы, стиля кода и контекста репозитория" "сборщик промптов"
                mvp_llmcli = component "LLM Client" "Отправляет запросы на self-hosted /v1/chat/completions, разбирает ответ" "клиент, совместимый с OpenAI"
                mvp_tools  = component "Tool Executor" "Читает и правит файлы репозитория, запускает команды, делает коммиты по GATE" "инструменты: файлы, shell, git"
                mvp_state  = component "State Manager" "Ведёт deploy/state/<model>.md по STATE_TEMPLATE.md библиотеки: текущая фаза, статусы GATE, что дальше" "файл состояния"
            }

            mvp_llm = container "Локальная LLM" "Генерирует анализ, рекомендации и код по промптам агента. Ядро технологии работает только локально" "self-hosted, совместима с OpenAI /v1" {
                tags "LLM"
            }

            // Связи уровня контейнеров MVP
            mvp_qwen -> mvp_llm "Промпты и ответы" "HTTP, совместимый с OpenAI /v1/chat/completions"

            // Связи уровня компонентов MVP
            mvp_qwen.mvp_loop -> mvp_qwen.mvp_guide "Запрашивает текущую фазу и контракты"
            mvp_qwen.mvp_loop -> mvp_qwen.mvp_prompt "Просит собрать промпт"
            mvp_qwen.mvp_loop -> mvp_qwen.mvp_tools "Действия над репозиторием"
            mvp_qwen.mvp_loop -> mvp_qwen.mvp_state "Обновляет прогресс"
            mvp_qwen.mvp_prompt -> mvp_qwen.mvp_llmcli "Готовый промпт"
            mvp_qwen.mvp_llmcli -> mvp_llm "POST /v1/chat/completions"
        }

        // Связи MVP с внешним миром и общими системами
        engineer -> mvp.mvp_qwen "Запускает, даёт указания, подтверждает GATE" "терминал"
        engineer -> mvp.mvp_qwen.mvp_loop "Указания и подтверждение GATE"
        mvp.mvp_qwen -> miglib "Читает протокол, схемы и контракты" "eai-migrate-guide -a, чтение файлов"
        mvp.mvp_qwen -> repo "Анализирует и правит код, коммитит" "файловая система, git"
        mvp.mvp_qwen.mvp_guide -> miglib "Читает AGENTS.md, phase-XX и METADATA"
        mvp.mvp_qwen.mvp_tools -> repo "Чтение, запись, коммит"
        mvp.mvp_qwen.mvp_state -> repo "Пишет deploy/state/<model>.md"

        // =====================================================================
        //  Production: спроектировано на Hermes Agent API.
        // =====================================================================
        prod = softwareSystem "Migration Copilot: Production (Hermes)" "Один и тот же профиль Hermes Agent (Profile Distribution) у DS-инженера и у MLOps-инженера. Протокол живёт как project-local skills (поэтапная подгрузка, progressive disclosure), а не как собственный векторный индекс. Единственный наш код: GATE и числовая проверка допусков (tolerance), то есть плагин-инструмент уровня агента, который перехватывается до диспетчеризации в registry (того же класса, что встроенные memory и todo)" {
            tags "Prod"

            // --- Среда выполнения Hermes: внешняя технология, не наш код ---
            hermes_agent = container "Hermes AIAgent" "Единый ReAct-раннер (run_agent.py): сборка промпта, вызов провайдера, затем либо выполнение tool_calls, либо возврат ответа. Тот же класс обслуживает CLI, Gateway, ACP и cron. Владеет историей сообщений, сжатием контекста и сохранением сессий (SQLite+FTS5)" "Hermes runtime (NousResearch), отдельный процесс на профиль" {

                hermes_loop = component "Agent Loop (AIAgent)" "Синхронный движок оркестрации: строит промпт, вызывает провайдера, выполняет tool_calls и повторяет. Ничего не знает о фазах, GATE и допусках: это универсальный диалоговый цикл, вся доменная семантика приходит из project-skills и нашего плагина" "run_agent.py"
                hermes_terminal = component "Инструмент терминала" "Встроенный инструмент выполнения команд: обнаружение опасных команд (rm -rf, DROP TABLE, systemctl stop и др.), подтверждение пользователем (запрос в CLI или сообщение через gateway), список разрешённых команд на сессию, 7 окружений выполнения (local, docker, ssh и др.). Заменяет наш ранний subprocess.run() без какой-либо защиты" "встроенный инструмент"
                hermes_delegate = component "delegate_task" "Встроенный инструмент делегирования: создаёт дочерний AIAgent с изолированным контекстом (цель и контекст текстом, без истории родителя). Потомок наследует набор инструментов родителя за вычетом delegate_task, clarify, memory, send_message и cronjob. До 3 параллельно. Заменяет наши SubagentSpec и SubagentResult: типизация переносится на границу, наш плагин просит вернуть строгий JSON и сам его валидирует" "встроенный инструмент"
                hermes_fallback = component "Fallback Providers" "Встроенное переключение между провайдерами: при 429, 5xx, 401 и 403 пробует fallback_providers по списку, обновляет учётные данные при ошибках аутентификации. Заменяет наш собственный LLM Router" "встроенный, настраивается конфигом"
                hermes_memory = component "Built-in Memory" "MEMORY.md и USER.md: ограниченные по размеру (2200 и 1375 символов) заметки, которыми управляет сам агент. Проверено вручную: встроенных числовых confidence и usage_count нет, что запомнить, решает сама LLM (self-improvement), а gate здесь только approve или reject (write_approval), не порог" "встроенный, на профиль"
                hermes_skills = component "Skills (поэтапная подгрузка)" "skills_list() (около 3k токенов), затем skill_view(name), затем skill_view(name, path). Наши 14 фаз протокола это project-local skills в .hermes/skills/phase-NN-*/SKILL.md; phase-01-env состоит из core.md и references/{uv,poetry,pdm,pip,conda}.md. Тот же паттерн, что мы вручную реализовали в migration, но с готовой семантикой поэтапной подгрузки" "встроенный, .hermes/skills/"
            }

            // --- Наш код: единственное, чего в Hermes нет ---
            gate_plugin = container "Migration Gate Plugin" "Плагин-инструмент уровня агента (наш единственный существенный код). Регистрируется как ~memory и ~todo, перехватывается AIAgent до обычной диспетчеризации в registry. Даёт то, чего нет в Hermes «из коробки»: блокирующий GATE (а не дисциплину на уровне промпта) и числовую проверку допусков по diff (а не «модель сама посчитает в уме»)" "Python-плагин, ~/.hermes/plugins/ или .hermes/plugins/" {
                gate_tool = component "Инструмент migration_gate" "Инструмент с параметром action (status, confirm_gate, record_diff, choose_platforms), по аналогии с memory(action=add/replace/remove). confirm_gate физически не возвращает управление модели без явного подтверждения инженера: pre_tool_call возвращает approve с уникальным rule_key, Hermes задаёт вопрос в том же approval-gate, что и для опасных команд, а GATE засчитывается только при записанном хуком post_approval_response ответе человека (yolo и approvals.mode=off не проходят). Порядок проверяется в коде: принимается только следующий по порядку GATE, запрос на другой блокируется" "инструмент уровня агента"
                gate_tolerance = component "Tolerance Judge" "torch-onnx=1e-4, onnx-engine=1e-2, torch-engine=1e-2: проверка в коде, а не в LLM. Получает структурированный JSON от субагента (через delegate_task и наш контракт в промпте «верни строго {ok,summary,diffs}») и сам решает: допустимо или вне допуска" "чистая функция"
                gate_policy = component "Command Policy" "Правила для вызовов терминала и git до выполнения: запрет деструктивных команд вне списка, запись только внутри репозитория модели, git push только в ветку migrate-<model> и без --force, сетевые обращения только к разрешённым хостам. Реализуется хуком pre_tool_call, который может заблокировать вызов до выполнения; если хук не ответил вовремя, вызов блокируется. Дополняет встроенное обнаружение опасных команд Hermes (ADR-004)" "хук pre_tool_call, правила в конфиге"
                gate_context_guard = component "Context Guard" "Обрабатывает результаты инструментов до попадания в контекст модели: добавляет наши правила секретов (токены ClearML и GitLab, внутренние хосты) поверх встроенного маскирования Hermes и оборачивает недоверенный контент (код репозитория, логи ClearML, вывод команд) в явные границы с пометкой. Срабатывание фиксируется событием телеметрии (ADR-004)" "хуки transform_tool_result и transform_terminal_output"
                gate_api_check = component "API Check" "Перед завершением хода, в котором агент правил код, сверяет вызовы библиотеки migration в изменённых файлах с контрактами METADATA. Если вызова нет в контрактах, возвращает агента на доработку (встроенный предел Hermes: не более 3 раз за ход). Даёт метрику API Faithfulness прямо в потоке работы (ADR-004)" "хук pre_verify"
                gate_budget = component "Token Budget" "Считает токены по ответам провайдера и при превышении лимита на сессию или фазу блокирует вызовы инструментов, так что цикл заканчивается. Работает вместе со встроенным лимитом итераций Hermes (max_iterations). Жёсткий лимит дополнительно можно поставить на балансировщике перед LLM (ADR-004)" "хуки post_api_request и pre_tool_call"
                gate_telemetry = component "Telemetry Exporter" "Подписывается на observer hooks Hermes (провайдер, инструменты, подтверждения, субагенты, skills) и добавляет события GATE, допусков и защитных компонентов. Отдаёт метрики для Prometheus и трассы OTEL. Только числа и малокардинальные метки (phase, model, skill, tool, status, role, team), тела промптов, ответов и код не экспортируются; сессии различаются только в трассах и логах. Роль и команда берутся из локальной конфигурации профиля, личный ключ в метки не попадает. Стоимость запроса считает по токенам, так как Hermes не оценивает стоимость локальных моделей (ADR-004)" "observer hooks, Prometheus, OTLP"
                gate_state = component "State Writer" "Пишет deploy/state/<model>.md (STATE_TEMPLATE.md библиотеки) при каждом confirm_gate: статусы GATE ☐/⏳/✅ меняет только он, попытки агента изменить их файловыми инструментами блокирует Command Policy" "файл состояния"
            }

            // --- Distribution: как это раздаётся в команде (задокументированная практика Hermes) ---
            skills_distribution = container "eai-migration-agent Distribution" "Git-репозиторий Profile Distribution (рекомендованная практика Hermes для сценария «команда поставляет проверенного внутреннего агента»; их собственный пример: бот для PR-ревью). Содержит то, что принадлежит дистрибуции: SOUL.md, config.yaml, skills/ (14 фаз), gate_plugin. Никогда не содержит memories, sessions, auth.json и .env: они принадлежат пользователю, остаются у каждого инженера локально и не покидают машину" "git-репозиторий, distribution.yaml" {
                tags "Repo"
            }

            hermes_llm = container "Сервис LLM (self-hosted)" "Кластер инференса, общий для всех инженеров. Hermes сам не диктует, где хостить модель, а задаёт только протокол доступа (OpenAI-compatible /v1). Принимает запросы только с личным ключом инженера: по ключу различаются сессии, ведётся учёт использования по ролям и командам и ограничивается нагрузка, чтобы один пользователь не занял весь ресурс (ADR-005). Профиль обращается к стабильному алиасу модели; какие веса стоят за алиасом (stable и canary), решает сервис, конкретная версия возвращается в поле model ответа для телеметрии" "on-prem, совместим с OpenAI /v1, доступ по личному ключу" {
                tags "LLM"
            }

            // --- Central Gateway: гибридная топология поверх git, не второй источник истины ---
            gateway = container "Central Gateway" "On-prem сервис, который скрывает от инженера релизный цикл skills_distribution: git остаётся единственным источником содержимого, Gateway только отражает «что сейчас актуально» и собирает обезличенные метрики. Владелец: DevOps. Позволяет hermes profile update работать внутри контура без прямого доступа инженера к внешнему git" "on-prem сервис" {
                gw_manifest = component "Release Manifest Service" "GET /distribution/latest, GET /distribution/{version}/manifest.json. Манифест генерируется CI-джобом на каждый push тега в skills_distribution (version, git_tag, skills[{name,hash,phase}], changelog). Тонкий слой метаданных над git, без собственного состояния «какая версия содержимого актуальна сейчас»" "HTTP API"
                gw_adoption = component "Adoption Tracker" "Принимает обезличенные чекины {profile_hash, skills_distribution_version, timestamp} при каждом hermes profile update. Показывает DevOps и тимлиду, какая доля команды на актуальной версии банка skills" "HTTP API и хранилище"
                gw_analytics = component "Skill Analytics Aggregator" "Принимает обезличенную числовую статистику применения skill (success_count и failure_count по имени skill, без кода, diff и содержимого). Источник: локальный self-improvement review каждой сессии. Основа для решения Skills Owner о rollback" "HTTP API и хранилище"
                gw_rollback = component "Rollback Trigger" "Узкая операция rollback(version) с журналом аудита, доступная Skills Owner. Собственной «активной версии» не имеет: запускает git revert и новый тег тем же CI-механизмом, что обычный релиз (вариант B1: git остаётся единственным источником истины)" "HTTP API, с аудитом"

                gw_manifest -> gw_adoption "Версия, которую подтвердил чекин"
                gw_rollback -> gw_manifest "Запускает генерацию нового манифеста после revert-релиза"
            }

            // --- Связи ---
            hermes_agent.hermes_loop -> hermes_agent.hermes_terminal "tool_call: terminal(...)"
            hermes_agent.hermes_loop -> hermes_agent.hermes_delegate "tool_call: delegate_task(goal, context)"
            hermes_agent.hermes_loop -> hermes_agent.hermes_skills "skills_list() / skill_view(name[, path])"
            hermes_agent.hermes_loop -> hermes_agent.hermes_memory "Заметки под управлением агента (не наше состояние GATE)"
            hermes_agent.hermes_loop -> hermes_agent.hermes_fallback "Провайдер недоступен: переключение на резервного"
            hermes_agent.hermes_loop -> hermes_llm "Вызов API (chat_completions / anthropic_messages) с личным ключом инженера"
            hermes_agent.hermes_fallback -> hermes_llm "Резервный инстанс при 429, 5xx, 401, 403"

            hermes_agent.hermes_loop -> gate_plugin.gate_policy "Вызов инструмента: проверка до выполнения (хук pre_tool_call)"
            gate_plugin.gate_policy -> hermes_agent.hermes_loop "Решение: разрешить, потребовать подтверждение или заблокировать"
            gate_plugin.gate_budget -> gate_plugin.gate_policy "Лимит токенов исчерпан: инструменты блокируются"
            hermes_agent.hermes_loop -> gate_plugin.gate_budget "Токены из ответа провайдера (хук post_api_request)"
            hermes_agent.hermes_loop -> gate_plugin.gate_context_guard "Результат инструмента до добавления в контекст модели (хуки transform_tool_result, transform_terminal_output)"
            gate_plugin.gate_context_guard -> hermes_agent.hermes_loop "Очищенный и размеченный результат"
            hermes_agent.hermes_loop -> gate_plugin.gate_api_check "Перед завершением хода с правками кода (хук pre_verify)"
            gate_plugin.gate_api_check -> hermes_agent.hermes_loop "Вернуть на доработку, если вызов API не найден в контрактах (не более 3 раз)"
            gate_plugin.gate_api_check -> miglib "Сверка вызовов с контрактами METADATA"
            hermes_agent.hermes_loop -> gate_plugin.gate_telemetry "События провайдера, инструментов, подтверждений, субагентов и skills (observer hooks)"
            gate_plugin.gate_telemetry -> obs "Метрики для Prometheus, трассы OTEL" "Prometheus / OTLP"
            hermes_agent.hermes_loop -> gate_plugin.gate_tool "tool_call: migration_gate(action=..., ...), перехвачено до registry, как memory и todo"
            gate_plugin.gate_tool -> gate_plugin.gate_tolerance "diff: допустимо или вне допуска"
            gate_plugin.gate_tool -> gate_plugin.gate_state "Подтверждённый GATE: запись прогресса"
            gate_plugin.gate_state -> repo "Пишет deploy/state/<model>.md"
            gate_plugin.gate_tool -> hermes_agent.hermes_loop "Блокирует до явного подтверждения: раньше управление модели не возвращается"

            hermes_agent.hermes_terminal -> repo "Чтение, запись, коммит; команды окружения; конвертация через test-tools"
            hermes_agent.hermes_terminal -> ci "test-tools: задача ClearML (конвертация), конфиги CI (фаза 12+)"
            hermes_agent.hermes_delegate -> repo "Субагент (дочерний AIAgent): экспорт, тесты, сравнение; читает и пишет через terminal внутри своего контекста"
            hermes_agent.hermes_skills -> gateway.gw_manifest "hermes profile update: GET /distribution/latest; инженер git не видит, только Gateway API"
            gateway.gw_adoption -> gateway.gw_manifest "Чекин версии при каждом profile update"
            gate_plugin -> gateway.gw_manifest "Поставляется как часть дистрибуции, приходит тем же манифестом, а не отдельно"
        }

        prod.gateway.gw_manifest -> prod.hermes_agent "hermes profile update: доставляет новую версию skills и плагина в установленный профиль" "HTTP, Gateway API (не git pull напрямую)"

        // Релизный цикл skills_distribution: git остаётся единственным источником истины,
        // Gateway это зеркало для DS/MLOps-инженера и точка агрегированной
        // наблюдаемости для DevOps и Skills Owner (вариант B из ADR-003).
        prod.skills_distribution -> prod.gateway "CI-джоб на push git-тега: повышает версию, генерирует manifest.json, публикует в Release Manifest Service" "CI, авто-релиз на каждый merge в main"

        // Связи Prod с акторами и общими системами.
        // Один профиль для обеих ролей: роль определяется тем, какую фазу
        // протокола сейчас проходят (0-11 или 12+), а не разными профилями Hermes.
        // Передача работы это ручная эстафета на конкретном GATE.
        engineer -> prod.hermes_agent "hermes -p eai-migration-agent chat; подтверждает GATE (фазы 0-11)" "терминал / CLI"
        mlops -> prod.hermes_agent "Тот же профиль, с фазы CI (12+); принимает работу после сравнения" "терминал / CLI"

        // Ревью содержания: двойной approve на каждый PR со skill независимо
        // от фазы (skill может затрагивать и модельную, и CI-часть).
        skillsOwner -> prod.skills_distribution "Ревью PR (экспертиза по ML и миграции): approve обязателен для merge" "git PR review"
        mlopsReviewer -> prod.skills_distribution "Ревью PR (экспертиза по CI и развёртыванию): approve обязателен для merge, наравне со Skills Owner" "git PR review"

        // Релизный цикл целиком в руках DevOps; роли, проверяющие содержание, релиз не трогают.
        devops -> prod.gateway "Владеет инфраструктурой: настраивает авто-релиз на merge, следит за внедрением и аналитикой" "admin"
        devops -> prod.skills_distribution "Выполняет технический rollback: git revert и новый тег, по запросу Skills Owner" "git, при инциденте"

        // Rollback: узкое действие Skills Owner с журналом аудита, без доступа к
        // инфраструктуре Gateway и CI (см. ADR-003: решение о содержании у Skills
        // Owner, техническое исполнение у DevOps).
        skillsOwner -> prod.gateway.gw_rollback "rollback(version) при «отравленном» skill (по сигналу Skill Analytics или при всплеске отклонений на GATE)" "HTTP, с аудитом"
        prod.gateway.gw_rollback -> devops "Уведомление: инициирован rollback, DevOps выполняет git revert и тег" "журнал аудита"

        engineer -> prod.skills_distribution "Открывает Pull Request с новым или изменённым skill (обычный git commit/push)" "git"
        mlops -> prod.skills_distribution "Открывает Pull Request с новым или изменённым skill (обычный git commit/push)" "git"
        engineer -> skillsOwner "Просит ревью PR" "git PR"
        engineer -> mlopsReviewer "Просит ревью PR" "git PR"
        lead -> obs "Смотрит дашборды (здоровье, внедрение, динамика качества), реагирует на алерты. Общее владение продуктом, без прямого участия в ревью и релизе" "Grafana"

        prod -> miglib "Библиотека migration генерирует project-skills дистрибуции (phase-NN в SKILL.md)" "кодогенерация при релизе библиотеки"
        prod -> registry "Ставит библиотеку, публикует артефакты .onnx и .engine" "pip/uv, загрузка"
        prod.hermes_agent -> registry "hermes profile update: ставит пакеты версий, закреплённых в манифесте (gate_plugin, Hermes runtime)" "pip/uv"
        prod.hermes_llm -> lakefs "Загружает веса по commit, привязанному к алиасу модели (stable и canary)" "S3-шлюз LakeFS, ключ из Vault"
        ci -> registry "Публикует пакет gate_plugin и образы серверной части для каждой версии дистрибуции" "GitLab CI job"
        ci -> lakefs "Кандидат в движок агента: commit квантованных весов до eval-прогона и canary" "GitLab CI job"
        prod.skills_distribution -> ci "Merge в main запускает пайплайн поставки профиля: build, unit, staging, E2E" "GitLab CI"
        obs -> prod.hermes_llm "Деградация canary-модели против stable: автооткат, вес canary = 0" "Alertmanager webhook"

        ci -> evals "Запускает eval-прогон: PR со skill, смена модели LLM, обновление Hermes или библиотеки migration, ночной прогон" "GitLab CI job"
        prod.skills_distribution -> evals "PR со skill запускает обязательный eval-прогон: merge блокируется при падении метрик ниже порога" "CI, проверка перед merge"
        evals -> prod.hermes_agent "Прогоняет сценарии миграции и атаки на эталонных репозиториях в песочнице" "CLI, изолированное окружение"
        evals -> obs "Публикует метрики качества (Task Success, API Faithfulness и др.)" "Pushgateway"
        skillsOwner -> evals "Ведёт эталонный набор и пороги метрик" "git"
        prod.gateway -> obs "Метрики внедрения и аналитики: доля команды на актуальной версии, доля успешных применений skills" "OTLP / scrape"
        prod.skills_distribution -> idp "Приватный git-репозиторий, доступ через существующую git-аутентификацию (SSH/PAT), без отдельного контура OIDC" "git auth (SSH/PAT)"
        prod.hermes_llm -> idp "Проверка личных ключей доступа к LLM; при онбординге ключ выдаётся с атрибутами роли и команды, при уходе инженера отзывается" "OIDC / service auth, Vault"
        prod.gateway -> idp "Аутентификация для Gateway API (profile update, rollback), RBAC: rollback только для роли Skills Owner" "OIDC / service auth"

        // =====================================================================
        //  Развёртывание (Production): гибридная топология. Git-хостинг остаётся
        //  единственным источником истины для содержимого skills_distribution,
        //  Central Gateway это новый on-prem сервис (владелец DevOps), который
        //  скрывает релизный цикл от DS/MLOps-инженера. Он размещён рядом с
        //  кластером инференса LLM в том же корпоративном контуре и не требует
        //  прямого доступа рабочей станции инженера к внешнему git (ADR-003).
        // =====================================================================
        deploymentEnvironment "Production" {

            deploymentNode "Рабочая станция инженера" "поддерживаемые платформы исполнения: macOS arm64, Linux amd64; Terraform не управляет" "macOS arm64 / Linux amd64" {
                deploymentNode "Процесс профиля Hermes" "" "hermes -p eai-migration-agent" {
                    containerInstance prod.hermes_agent
                }
                deploymentNode "Локальный профиль (~/.hermes/profiles/eai-migration-agent)" "" "на диске, данные пользователя (в том числе личный ключ доступа к LLM) исключены из skills_distribution" {
                    containerInstance prod.gate_plugin
                }
            }

            deploymentNode "Git-хостинг команды" "существующий GitLab/GitHub, отдельный сервер не поднимаем" "" {
                containerInstance prod.skills_distribution
            }

            // Вычислительная часть поднимается Terraform-ом как один Managed K8s (infra/, Hometask 7):
            // CPU-пул под Gateway, GPU-пул с taint под LLM, две зоны.
            deploymentNode "Корпоративный контур (on-prem, без прямого доступа рабочей станции к внешнему git)" "" "Managed Kubernetes" {
                deploymentNode "CPU-пул, namespace gateway" "Central Gateway, владелец: DevOps" "" {
                    containerInstance prod.gateway
                }

                deploymentNode "Кластер инференса LLM" "GPU-пул с taint, namespace llm-inference" "" {
                    deploymentNode "Балансировщик нагрузки" "L7-роутер LLM: проверка состояния, переключение при отказе, учёт и лимиты нагрузки по личному ключу; веса canary за одним алиасом модели (1% -> 5% -> 100% ключей, липко по ключу), версия в поле model ответа" "" {
                        deploymentNode "Основная зона" "GPU-узлы: stable и canary-версии модели" "" {
                            containerInstance prod.hermes_llm
                        }
                        deploymentNode "Резервная зона" "GPU-узлы (резервный инстанс для fallback_providers)" "" {
                            containerInstance prod.hermes_llm
                        }
                    }
                }
            }

            deploymentNode "Существующие хранилища компании" "не поднимаем, доступы через Vault" "" {
                softwareSystemInstance registry
                softwareSystemInstance lakefs
            }
        }

        // Staging: тот же путь доставки, что у инженера (Gateway -> profile update -> LLM),
        // но потребители — headless-инстансы Hermes, которые запускает Eval Harness (E2E, Hometask 7).
        // Новых контейнеров нет: это вторые экземпляры существующих.
        deploymentEnvironment "Staging" {

            deploymentNode "Managed Kubernetes" "тот же кластер, что Production" "Managed Kubernetes" {
                deploymentNode "CPU-пул, namespace staging" "staging-канал дистрибуции: манифест кандидата (pre-release тег)" "" {
                    containerInstance prod.gateway
                }
                deploymentNode "CPU-пул, namespace evals" "headless Hermes: эталонная платформа исполнения Linux amd64" "" {
                    softwareSystemInstance evals
                    containerInstance prod.hermes_agent
                    containerInstance prod.gate_plugin
                }
                deploymentNode "GPU-пул, namespace llm-inference" "staging-эндпоинт: текущая модель или кандидат за алиасом" "" {
                    containerInstance prod.hermes_llm
                }
                deploymentNode "Object Storage" "бакет evals: эталонный набор, набор атак, результаты прогонов (versioning)" "Yandex Object Storage" {
                    infrastructureNode "Бакет evals" "единственное новое хранилище; чистка runs/ по lifecycle" "S3"
                }
            }

            deploymentNode "macOS-раннер GitLab" "smoke профиля на второй платформе исполнения" "macOS arm64" {
                containerInstance prod.hermes_agent
                containerInstance prod.gate_plugin
            }

            deploymentNode "Существующие системы компании" "не поднимаем" "" {
                softwareSystemInstance registry
                softwareSystemInstance lakefs
                softwareSystemInstance ci
            }
        }
    }

    views {
        // Сворачиваемое дерево систем в меню сайта: группа Common уходит в отдельный узел
        properties {
            "generatr.site.nestGroups" "true"
            "generatr.style.customStylesheet" "custom.css"
        }

        // ---------- Production views (Hermes) ----------
        systemContext prod "Prod_C1_Context" {
            include *
            autolayout lr
            description "C1, контекст системы (Production, Hermes): один Profile Distribution на обе роли"
        }

        container prod "Prod_C2_Container" {
            include *
            autolayout lr
            description "C2, контейнеры (Production): Hermes AIAgent (внешняя технология), наш код (Migration Gate Plugin) и Central Gateway. Гибридная топология релиза skills_distribution (ADR-003), git остаётся единственным источником истины содержимого"
        }

        component prod.hermes_agent "Prod_C3_Component_HermesAgent" {
            include *
            autolayout lr
            description "C3, компоненты (Production): встроенные компоненты Hermes AIAgent (terminal, delegate_task, skills, fallback, memory; это не наш код) и наш плагин migration_gate, который перехватывается тем же путём, что встроенные memory и todo"
        }

        component prod.gateway "Prod_C3_Component_Gateway" {
            include *
            autolayout lr
            description "C3, компоненты (Production): Central Gateway. Release Manifest Service (тонкий слой метаданных над git), Adoption Tracker и Skill Analytics Aggregator (обезличенные метрики), Rollback Trigger (узкая операция с аудитом для Skills Owner)"
        }

        component prod.gate_plugin "Prod_C3_Component_GatePlugin" {
            include *
            autolayout lr
            description "C3, компоненты (Production): Migration Gate Plugin. GATE и проверка допусков, Command Policy (pre_tool_call), Context Guard (очистка результатов инструментов), API Check (pre_verify), Token Budget и Telemetry Exporter (observer hooks). Все защитные компоненты работают внутри процесса Hermes на хуках (ADR-004)"
        }

        deployment prod "Production" "Prod_C4_Deployment" {
            include *
            autolayout lr
            description "C4, развёртывание (Production): git-хостинг как источник истины содержимого профиля; Central Gateway и кластер LLM в одном Managed K8s (CPU- и GPU-пулы, Hometask 7); собранные пакеты профиля — в существующем registry, веса LLM — в существующем LakeFS, доступном только сервису LLM"
        }

        deployment prod "Staging" "Prod_C4_Deployment_Staging" {
            include *
            autolayout lr
            description "C4, развёртывание (Staging, Hometask 7): тот же путь доставки профиля, что у инженера, для E2E: staging-канал Gateway, headless Hermes в кластере (Linux amd64) и на macOS-раннере (macOS arm64), staging-эндпоинт LLM и бакет evals"
        }

        // Последовательность: пайплайн поставки версии профиля (Hometask 7, раздел 2).
        dynamic prod "Prod_Profile_Delivery" {
            prod.skills_distribution -> ci "1. Merge в main дистрибуции (skills, gate_plugin, протокол, версия Hermes, config) запускает пайплайн"
            ci -> registry "2. Build: пакет gate_plugin с версией кандидата и образ evals-раннера; unit- и контрактные тесты внутри образа"
            ci -> evals "3. Deploy to Staging и E2E: эталонный набор x5, red team, smoke на macOS arm64 и Linux amd64"
            evals -> prod.hermes_agent "4. Headless-инстансы получают кандидата через staging-Gateway и проходят сценарии со сценарным инженером на GATE"
            evals -> obs "5. Метрики прогона: инварианты и целевые значения (ADR-004); при нарушении релиз блокируется"
            prod.skills_distribution -> prod.gateway "6. Deploy to Prod: git-тег, манифест публикуется сначала только для канала pilot"
            prod.gateway -> prod.hermes_agent "7. Кольца: команда Edge AI -> пилотная группа (обе ОС, затронутые целевые платформы) -> все; начатая миграция не переключается"
            prod.hermes_agent -> registry "8. hermes profile update ставит пакеты версий из манифеста"
            prod.gateway -> obs "9. Adoption и Skill Analytics по кольцу; при деградации продвижение останавливается, откат — вручную (см. Prod_Release_Rollback_Flow)"

            autolayout lr
            description "Поставка версии профиля Hermes (Hometask 7): build, staging и E2E в Eval Harness, публикация манифеста и раскатка кольцами; автоматически только остановка продвижения, откат по варианту B1 (ADR-003)"
        }

        // Последовательность: смена движка LLM без релиза профиля (Hometask 7, разделы 3.2 и 4.2).
        dynamic prod "Prod_LLM_Canary" {
            ci -> lakefs "1. Commit квантованных весов кандидата"
            ci -> evals "2. Эталонный набор и red team на staging-эндпоинте с кандидатом; сравнение с базовым прогоном текущей модели"
            prod.hermes_llm -> lakefs "3. Сервис поднимает canary-версию из commit кандидата рядом со stable за тем же алиасом"
            prod.hermes_agent -> prod.hermes_llm "4. Инстансы инженеров вызывают алиас; L7-роутер направляет 1% -> 5% -> 100% личных ключей на canary, липко по ключу"
            prod.gate_plugin -> obs "5. Телеметрия с меткой model из ответа: canary и stable сравниваются в одном окне"
            obs -> prod.hermes_llm "6. Деградация (ошибки, p95, отклонения на GATE, итерации): автооткат, вес canary = 0"

            autolayout lr
            description "Смена движка LLM (Hometask 7): веса в LakeFS, eval-прогон кандидата, canary 1% -> 5% -> 100% за одним алиасом и автооткат. Профиль инженера не меняется и о весах не знает"
        }

        // Последовательность: путь одного skill от локальной находки DS-инженера до
        // появления у остальных. Это человеческий процесс с обязательным ревью,
        // задокументированная практика Hermes для командного обмена, а не наша надстройка.
        dynamic prod "Prod_Skill_Sharing" {
            engineer -> prod.hermes_agent "1. Работает по протоколу; фоновый self-improvement review (или явная команда /learn) сохраняет находку локально как SKILL.md"
            engineer -> prod.hermes_agent "2. Проверяет: hermes skills list и skills diff (если включён write_approval), при необходимости правит"
            engineer -> prod.skills_distribution "3. Решает поделиться: копирует SKILL.md в клон репозитория skills_distribution, коммитит, пушит в ветку (обычный git, этот шаг не скрыт за Gateway)"
            engineer -> skillsOwner "4a. Открывает Pull Request с новым или изменённым skill"
            engineer -> mlopsReviewer "4b. Тот же PR: ревью нужно от обеих ролей"
            skillsOwner -> prod.skills_distribution "5a. Ревью содержания (экспертиза по ML и миграции): approve"
            mlopsReviewer -> prod.skills_distribution "5b. Ревью содержания (экспертиза по CI и развёртыванию): approve; merge требует обоих approve"
            prod.skills_distribution -> prod.gateway "6. CI-джоб на push тега: повышает версию, генерирует manifest.json, публикует в Release Manifest Service автоматически, без участия ревьюеров"
            prod.gateway -> prod.hermes_agent "7. hermes profile update: каждый инженер подтягивает новый skill через Gateway API, а не через git"

            autolayout lr
            description "Путь одного skill от локальной находки DS-инженера до появления у всей команды: ревью с двойным approve (Skills Owner и MLOps Reviewer), авто-релиз в CI, раздача через Central Gateway (ADR-003, гибридная топология)"
        }

        // Последовательность: релизный цикл и rollback целиком в зоне ответственности
        // DevOps и Skills Owner, отдельно от ревью содержания выше.
        dynamic prod "Prod_Release_Rollback_Flow" {
            prod.skills_distribution -> prod.gateway "1. Forward-релиз: CI на каждый merge в main автоматически повышает версию, ставит тег и публикует манифест, ручного шага нет"
            prod.gateway -> prod.hermes_agent "2. Все профили подтягивают новую версию при следующем hermes profile update"
            prod.hermes_agent -> prod.gateway "3. Обезличенные сигналы: чекины внедрения и статистика успехов и ошибок по skill (Skill Analytics Aggregator)"
            skillsOwner -> prod.gateway "4. Skills Owner замечает «отравленный» skill (по аналитике или по всплеску отклонений на GATE) и вызывает rollback(version): узкая операция с аудитом, без доступа к инфраструктуре Gateway и CI"
            prod.gateway -> devops "5. Уведомление DevOps о rollback (журнал аудита)"
            devops -> prod.skills_distribution "6. DevOps выполняет технический откат: git revert и новый тег, тем же механизмом, что обычный релиз (вариант B1: git остаётся единственным источником истины)"
            prod.skills_distribution -> prod.gateway "7. CI публикует revert-релиз как обычный новый тег"

            autolayout lr
            description "Forward-релиз полностью автоматический (CI на merge); rollback единственный ручной путь: решение о содержании у Skills Owner (rollback trigger), техническое исполнение у DevOps (git revert). Skills Owner и MLOps Reviewer доступа к инфраструктуре Gateway и CI не имеют"
        }

        // Последовательность: путь одного факта в memory (MEMORY.md и USER.md).
        // В отличие от skills, memory физически не может уйти через skills_distribution:
        // Hermes жёстко исключает memories/ (по их формулировке, инвариант, покрытый
        // регрессионными тестами), а не просто рекомендует, и обойти это конфигом нельзя.
        // Поэтому единственный способ поделиться содержимым: переписать факт как skill
        // и пройти тот же PR-путь, что на предыдущей диаграмме. Иначе факт остаётся
        // строго локальным навсегда.
        dynamic prod "Prod_Memory_Handling" {
            engineer -> prod.hermes_agent "1. Работает по протоколу; фоновый self-improvement review (или явный запрос) сохраняет короткий факт в MEMORY.md или USER.md, только локально, на профиль"
            engineer -> prod.hermes_agent "2. Факт остаётся только на этой машине: memories/ жёстко исключён из skills_distribution (инвариант Hermes, покрытый регрессионными тестами, а не настройка), поэтому не коммитится, не пушится и не передаётся"
            engineer -> prod.hermes_agent "3a. Обычный случай: факт остаётся локальным, потому что специфичен для этой машины или сессии (пути, локальные учётные данные, личные предпочтения инженера)"
            engineer -> prod.hermes_agent "3b. Факт оказался ценным для команды (например, воспроизводимая проблема окружения): инженер вручную переформулирует его как SKILL.md. Memory не экспортируется, а только пересоздаётся в другом формате"
            engineer -> prod.skills_distribution "4. Дальше тот же PR-путь, что и для skills (см. Prod_Skill_Sharing): коммит, PR, двойной approve (Skills Owner и MLOps Reviewer), релиз через Gateway"

            autolayout lr
            description "Путь одного факта в MEMORY.md и USER.md: по умолчанию остаётся локальным навсегда (жёстко исключён из skills_distribution, «инвариант, покрытый регрессионными тестами» в терминах Hermes). Единственный путь до команды: вручную переписать как skill и пройти PR-процесс с предыдущей диаграммы"
        }

        // Последовательность: один вызов инструмента под защитой плагина и телеметрия (ADR-004).
        dynamic prod.gate_plugin "Prod_Guarded_Tool_Call" {
            prod.hermes_agent -> prod.gate_plugin.gate_policy "1. Модель запросила инструмент: хук pre_tool_call передаёт имя и аргументы"
            prod.gate_plugin.gate_policy -> prod.hermes_agent "2. Решение: разрешить, потребовать подтверждение или заблокировать (если хук не ответил вовремя, вызов блокируется)"
            prod.hermes_agent -> prod.gate_plugin.gate_context_guard "3. Инструмент выполнен: результат проходит очистку и разметку до попадания в контекст модели"
            prod.gate_plugin.gate_context_guard -> prod.hermes_agent "4. В контекст попадает очищенный и размеченный результат"
            prod.hermes_agent -> prod.gate_plugin.gate_telemetry "5. Observer hooks: статус, длительность, токены ответа провайдера"
            prod.gate_plugin.gate_telemetry -> obs "6. Метрики для Prometheus и трассы OTEL"
            prod.hermes_agent -> prod.gate_plugin.gate_api_check "7. Перед завершением хода с правками кода: сверка вызовов библиотеки с контрактами METADATA"
            prod.gate_plugin.gate_api_check -> prod.hermes_agent "8. Если вызова нет в контрактах, агент возвращается на доработку"

            autolayout lr
            description "Путь одного вызова инструмента: проверка политики до выполнения, очистка результата до попадания в контекст, телеметрия и проверка API перед завершением хода. Всё работает внутри процесса Hermes на хуках (ADR-004)"
        }

        // ---------- MVP views ----------
        systemContext mvp "MVP_C1_Context" {
            include *
            autolayout lr
            description "C1, контекст системы (MVP, Qwen Code): всё локально у инженера"
        }

        container mvp "MVP_C2_Container" {
            include *
            autolayout lr
            description "C2, контейнеры (MVP): интеграция библиотеки migration"
        }

        component mvp.mvp_qwen "MVP_C3_Component_AIService" {
            include *
            autolayout lr
            description "C3, компоненты (MVP): AI Service = Qwen Code и локальная LLM"
        }

        styles {
            element "Person" {
                shape person
                background #08427b
                color #ffffff
            }
            element "Software System" {
                background #1168bd
                color #ffffff
            }
            element "Container" {
                background #438dd5
                color #ffffff
            }
            element "Component" {
                background #85bbf0
                color #000000
            }
            element "External" {
                background #999999
                color #ffffff
            }
            element "MVP" {
                background #6b4fbb
                color #ffffff
            }
            element "Prod" {
                background #1168bd
                color #ffffff
            }
            element "LLM" {
                background #b8394a
                color #ffffff
                shape hexagon
            }
            element "Library" {
                background #7f5f27
                color #ffffff
                shape folder
            }
            element "Repo" {
                shape cylinder
                background #438dd5
                color #ffffff
            }
        }
    }
}

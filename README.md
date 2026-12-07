# GeckoFly Messenger

Бэкенд мессенджера: Spring Boot 3 (Java 21), PostgreSQL 15, REST + WebSocket (STOMP), nginx с TLS перед ним.

Ниже — развёртывание в **minikube** через Helm-чарт `charts/messenger`. Команды проверены для bash (Linux, macOS, WSL на Windows); там, где в PowerShell команда отличается, она приведена отдельно.


## Что разворачивается

```
                 port-forward :8443
                        │
              ┌─────────▼─────────┐
              │  messenger-nginx  │  Deployment, TLS, /api/ и /ws-native
              └─────────┬─────────┘
                        │ :8080
              ┌─────────▼─────────┐     PVC messenger-backend-storage
              │ messenger-backend │────  (загруженные файлы, аватары)
              └─────────┬─────────┘
                        │ :5432
              ┌─────────▼─────────┐     PVC postgres-data-messenger-postgres-0
              │ messenger-postgres│────  (данные БД)
              └───────────────────┘     StatefulSet
```

| Компонент | Ресурс | Зачем так |
|---|---|---|
| PostgreSQL | StatefulSet + headless Service | стабильное имя пода и свой том через `volumeClaimTemplates` |
| Бэкенд | Deployment, `strategy: Recreate` | Recreate останавливает старый Pod перед запуском нового, чтобы при обновлении обе версии backend не писали в общий том одновременно |
| nginx | Deployment + ConfigMap + TLS Secret | TLS-терминация, проксирование REST и WebSocket, большие загрузки |
| Секреты | создаются вручную, в чарт не входят | пароли не попадают ни в git, ни в values |

## Требования

- [Docker](https://docs.docker.com/get-docker/) (или Docker Desktop)
- [minikube](https://minikube.sigs.k8s.io/docs/start/) 1.32+
- [kubectl](https://kubernetes.io/docs/tasks/tools/)
- [Helm](https://helm.sh/docs/intro/install/) 4.0.4 - проверенная версия
- `openssl` (есть в Linux/macOS, необходима установка в PowerShell)

Все команды выполняются из корня репозитория.

## 1. Запуск minikube

```bash
minikube start --cpus=2 --memory=4096
```

## 2. Секреты

Скопируйте примеры в папку `local/` (она в `.gitignore`) и замените значения:

```bash
mkdir -p local
cp deploy/examples/postgres.env deploy/examples/backend.env local/
```

PowerShell:

```powershell
New-Item -ItemType Directory -Force local | Out-Null
Copy-Item deploy/examples/postgres.env, deploy/examples/backend.env local/
```

| Файл | Ключи |
|---|---|
| `local/postgres.env` | `password` — пароль PostgreSQL |
| `local/backend.env` | `jwt-secret` — ключ подписи JWT (≥ 32 символа); `admin-login`, `admin-password`, `admin-display-name` — супер-администратор, создаётся при первом старте |

Случайный ключ для `jwt-secret`: `openssl rand -base64 48`.

Самоподписанный сертификат для nginx (для PowerShell необходимо установить openssl):

```bash
openssl req -x509 -nodes -newkey rsa:2048 -days 365  -keyout local/tls.key -out local/tls.crt -subj "/CN=localhost" -addext 'subjectAltName=DNS:localhost,IP:127.0.0.1'
```

Создайте namespace и секреты в кластере:

```bash
kubectl create namespace messenger
kubectl -n messenger create secret generic postgres-secret --from-env-file=local/postgres.env
kubectl -n messenger create secret generic backend-secret  --from-env-file=local/backend.env
kubectl -n messenger create secret tls nginx-tls --cert=local/tls.crt --key=local/tls.key
```

## 3. Сборка образа

Тег задаётся один раз в переменной и дальше используется везде:

```bash
IMAGE_TAG=$(git rev-parse --short HEAD)
docker build -t messenger-backend:$IMAGE_TAG .
minikube image load messenger-backend:$IMAGE_TAG
```

PowerShell:

```powershell
$IMAGE_TAG = git rev-parse --short HEAD
docker build -t messenger-backend:$IMAGE_TAG .
minikube image load messenger-backend:$IMAGE_TAG
```

> Альтернатива без локального Docker: `minikube image build -t messenger-backend:$IMAGE_TAG .` собирает образ сразу внутри minikube.

## 4. Установка чарта

```bash
helm upgrade --install messenger ./charts/messenger -n messenger \
  --set image.tag=$IMAGE_TAG --wait --timeout 5m
```

PowerShell — то же одной строкой:

```powershell
helm upgrade --install messenger ./charts/messenger -n messenger --set image.tag=$IMAGE_TAG --wait --timeout 5m
```

`--wait` дожидается, пока все поды станут готовы (бэкенд стартует до минуты).

## 5. Проверка

```bash
kubectl -n messenger get pods,svc,pvc     # все поды 1/1 Running, PVC Bound
```

Доступ с компьютера — оставьте port-forward работать в отдельном терминале:

```bash
kubectl -n messenger port-forward svc/messenger-nginx 8443:https
```

```bash
curl --cacert local/tls.crt https://localhost:8443/api/system/ping
# {"status":"ok","message":"Server is running",...}
```
```powershell
curl.exe --cacert local/tls.crt https://localhost:8443/api/system/ping
```

В Windows PowerShell 5 `curl` — это алиас другой команды, используйте `curl.exe -k ...` или `Invoke-RestMethod -SkipCertificateCheck` (PowerShell 7).

Вход администратором:

```bash
curl -k -X POST https://localhost:8443/api/auth/loginByLogin \
  -H "Content-Type: application/json" \
  -d '{"login":"admin","password":"<admin-password из backend.env>"}'
```

Клиенты подключаются к `https://localhost:8443/api/` и `wss://localhost:8443/ws-native`. Сертификат самоподписанный — клиенту нужно ему доверять (или отключить проверку для локального теста).

## Обновление и откат

```bash
IMAGE_TAG=$(git rev-parse --short HEAD)
docker build -t messenger-backend:$IMAGE_TAG . && minikube image load messenger-backend:$IMAGE_TAG
helm upgrade messenger ./charts/messenger -n messenger --reuse-values --set image.tag=$IMAGE_TAG --wait --rollback-on-failure

helm history messenger -n messenger
helm rollback messenger 1 -n messenger --wait #Необходимый номер (в примере 1) берется из helm history
```

`--rollback-on-failure` сам откатывает релиз, если новые поды не стали готовы за время `--timeout`. Это важно: у бэкенда стратегия `Recreate`, старый под останавливается до старта нового, и неудачное обновление без отката означает простой.

## Удаление

Используем заданные в начале имена namespace и релиза:
```bash
helm uninstall messenger -n messenger
```

Данные при этом **сохраняются**: PVC базы (`postgres-data-messenger-postgres-0`) создан через `volumeClaimTemplates`, а PVC файлов помечен `helm.sh/resource-policy: keep`. Повторная установка подхватит их.

Удалить всё включая PVC и секреты:

```bash
kubectl delete namespace messenger
```

## Параметры чарта

Основные значения из `charts/messenger/values.yaml`:

| Параметр | По умолчанию | Описание |
|---|---|---|
| `image.repository` | `messenger-backend` | образ бэкенда |
| `image.tag` | `7ff2106` | тег образа |
| `postgres.database` / `postgres.username` | `messenger` / `postgres` | БД и пользователь |
| `postgres.existingSecret` | `postgres-secret` | Secret с ключом `password` |
| `postgres.persistence.size` | `1Gi` | размер тома БД |
| `backend.existingSecret` | `backend-secret` | Secret с JWT и данными админа |
| `backend.persistence.size` | `5Gi` | размер тома для файлов |
| `nginx.tlsSecretName` | `nginx-tls` | TLS Secret |
| `nginx.service.port` | `443` | порт nginx |
| `*.resources` | см. values | requests/limits для каждого компонента |

## Диагностика

```bash
kubectl -n messenger get events --sort-by=.lastTimestamp
kubectl -n messenger logs deploy/messenger-backend -c wait-for-postgres   # ожидание БД
kubectl -n messenger logs deploy/messenger-backend                        # логи приложения
kubectl -n messenger describe pod -l app.kubernetes.io/component=backend
```

- `ErrImagePull` / `ImagePullBackOff` — образ не загружен в minikube или тег в `--set image.tag` не совпадает с собранным (`minikube image ls | grep messenger`).
- `CreateContainerConfigError` — не создан один из Secret'ов или в нём нет нужного ключа.
- Бэкенд перезапускается — смотрите логи: чаще всего неверный пароль БД (например, Secret поменяли после первой инициализации тома Postgres).
- Системные поды minikube в `ImagePullBackOff`, предупреждение `Failing to connect to https://registry.k8s.io/` при `minikube start` — у контейнеров нет выхода в интернет. Проверьте файрвол хоста: цепочка FORWARD должна пропускать трафик с интерфейсов `docker0` и `br-*`.
- Вход возвращает 500 — проверьте длину `jwt-secret`: нужно не меньше 32 символов.

## Известные ограничения

Сознательно не сделано в рамках задачи «развернуть в minikube»:

- **Одна реплика бэкенда.** WebSocket-брокер встроенный (in-memory), поэтому несколько реплик не будут доставлять друг другу сообщения; для масштабирования нужен внешний брокер (RabbitMQ/Redis). Обновление идёт с коротким простоем (`Recreate`).
- **PostgreSQL в кластере без бэкапов и репликации.** Для прода — управляемая БД или оператор (CloudNativePG).
- **Самоподписанный сертификат и port-forward** вместо Ingress + cert-manager.
- **Секреты создаются вручную.** Для реальной среды — Sealed Secrets / External Secrets.
- **Push-уведомления (Firebase) отключены**: service-account в чарт не монтируется.
- **Нет CI** для сборки образа и `helm lint`.

## Docker Compose

Старый вариант запуска через `docker-compose.yml` сохранён. Для него нужны `.env` (см. `.env.example`) и сертификат в `ssl/cert.pem` / `ssl/key.pem` (команда генерации — как выше, с путями `ssl/`).

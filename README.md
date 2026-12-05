# GeckoFly Messenger

## Перед запуском

Необходимо: Docker (Docker Desktop), Minikube, `kubectl` и Helm.

Необходимые файлы и значения перед запуском <br>(в качестве примера все файлы помещены в папку /local):

| Файл | Содержимое |
|---|---|
| `postgres.env` | `password` - пароль PostgreSQL. |
| `backend.env` | `jwt-secret`; <br><br>'`admin-login`, `admin-display-name` и `admin-password` нужны для создания супер-админи при первом запуске бекенда. |
| `tls.crt` и `tls.key` | Сертификат Nginx и закрытый ключ.|

## Запуск

Команды выполняются из корня репозитория:

```
#Запуск minikube
minikube start

#Сборка контейнера и загрузка в minikube
docker build -t messenger-backend:7ff2106 .
minikube image load messenger-backend:7ff2106

#Создание namespace и секретов
kubectl --context=minikube create namespace messenger
kubectl --context=minikube -n messenger create secret generic postgres-secret "--from-env-file=local/postgres.env"
kubectl --context=minikube -n messenger create secret generic backend-secret "--from-env-file=local/backend.env"
kubectl --context=minikube -n messenger create secret tls nginx-tls "--cert=local/tls.crt" "--key=local/tls.key"

#Запуск helm-chart и проверка
helm upgrade --install messenger ./charts/messenger --kube-context minikube -n messenger --wait
kubectl --context=minikube -n messenger get pods,svc,pvc
```

После установки следует проверить, что все Pod показывают `1/1 Running`, а PVC - `Bound`.

Для доступа к приложению выполнить эту команду и оставить в отдельном терминале:

```
kubectl --context=minikube -n messenger port-forward svc/messenger-nginx 8443:443
```

Проверка с компьютера для самоподписанного сертификата:

```
curl.exe --cacert "local/tls.crt" https://localhost:8443/api/system/ping
```

Ожидаемый ответ содержит `"status":"ok"`.

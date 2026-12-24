# Приём телеметрии ПРОМЕТЕЙ (HTTP, версия 1.0)

## Endpoint

`POST /api/v1/telemetry`

Заголовки:

```http
Content-Type: application/json
Authorization: Bearer <DEVICE_TOKEN>
```

## Пример сообщения

```json
{
  "schema_version": "1.0",
  "message_id": "msg-20261216-000001",
  "device_code": "BOILER-CTRL-001",
  "sent_at": "2026-12-16T13:45:00Z",
  "measurements": [
    {
      "channel_code": "TEMP_SUPPLY",
      "value": 72.5,
      "unit": "°C",
      "quality": "GOOD"
    },
    {
      "channel_code": "PRESSURE_ALARM",
      "value": false,
      "unit": null,
      "quality": "GOOD"
    }
  ]
}
```

## Правила

- `device_code` должен совпадать с кодом устройства, которому выдан токен.
- Устройство и каналы должны быть заранее зарегистрированы в ПРОМЕТЕЕ.
- `channel_code` — код канала внутри конкретного устройства.
- `value` — число для канала `NUMBER`, boolean для `BOOLEAN`.
- `unit` должна совпадать с единицей, настроенной у канала. Если у канала единица не задана, передавайте `null`.
- `sent_at` — ISO 8601 с часовым поясом, например `2026-12-16T13:45:00Z`; допускается отклонение не более 40 минут от текущего времени (в прошлое или будущее).
- `message_id` — уникален для сообщения; повторная отправка того же сообщения не создаст повторные записи для тех же каналов.
- `quality`: `GOOD`, `UNCERTAIN`, `BAD`.
- В одном сообщении максимум 100 измерений.

## Ответ

Успешный приём возвращает HTTP 202:

```json
{
  "status": "accepted",
  "device_code": "BOILER-CTRL-001",
  "message_id": "msg-20261216-000001",
  "received_at": "2026-12-16T13:45:01.123Z",
  "measurements_received": 2,
  "measurements_saved": 2,
  "duplicates_skipped": 0
}
```

Ошибки:
- `400` — некорректный JSON, несовпадение канала/типа/единицы или `sent_at` вне окна ±40 минут;
- `401` — отсутствует или неверен токен устройства;
- `500` — внутренняя ошибка сервера.

## Создание токена устройства

Для каждого устройства создайте отдельный случайный токен. Не храните его открытым текстом в базе.

В каталоге `apps/api` выполните в PowerShell:

```powershell
$token = node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"
$hash = node -e "const c=require('crypto'); console.log(c.createHash('sha256').update(process.argv[1]).digest('hex'))" $token
Write-Host "DEVICE TOKEN: $token"
Write-Host "SHA256 HASH:  $hash"
```

Сохраните `DEVICE TOKEN` в защищённом месте контроллера. В БД добавьте только SHA-256 хеш:

```sql
INSERT INTO device_credentials ("id", "deviceId", "name", "secretHash")
VALUES (
  gen_random_uuid(),
  '<DEVICE_UUID>',
  'HTTP telemetry token',
  '<SHA256_HASH>'
);
```

Подставьте UUID существующего устройства и хеш из PowerShell. Не отправляйте токен в переписке и не коммитьте его в Git.

## Проверка через PowerShell

Сохраните сообщение в `telemetry.json`, затем выполните:

```powershell
$token = "ВАШ_DEVICE_TOKEN"
Invoke-RestMethod `
  -Method Post `
  -Uri "http://localhost:3000/api/v1/telemetry" `
  -Headers @{ Authorization = "Bearer $token" } `
  -ContentType "application/json" `
  -InFile ".\telemetry.json"
```

## Ограничения первой версии

- Реализован HTTP-приём; MQTT-адаптер ещё не реализован.
- Обработка порогов и создание аварийных событий пока не входят в этот endpoint.
- `receivedAt` выставляется базой автоматически.
- `sent_at` используется как `recordedAt`.
- Токен проверяется по SHA-256 хешу из `device_credentials`.
- Устройство переводится в `ONLINE` при успешном приёме.

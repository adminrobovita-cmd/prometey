# ПРОМЕТЕЙ — миграция целостности основной иерархии

В комплекте:
- `schema.prisma` — исходная Prisma-схема с пятью дополнительными составными уникальными ключами.
- `prisma/migrations/20261203160000_enforce_core_scope_integrity/migration.sql` — SQL-миграция с составными внешними ключами.

## Важно

Это подготовленный комплект на основе переданных `shema.txt` и `migration.txt`.
Он не запускался на вашей рабочей базе и не является подтверждением успешной миграции.
Существующие одноколоночные внешние ключи намеренно сохраняются.
Миграция рассчитана на PostgreSQL 16.

## Порядок применения на рабочем компьютере

1. Сделайте резервную копию базы:

```powershell
docker exec prometey-postgres pg_dump -U prometey -d prometey -Fc -f /tmp/prometey-before-integrity.dump
docker cp prometey-postgres:/tmp/prometey-before-integrity.dump .\prometey-before-integrity.dump
```

2. Сначала проверьте SQL на копии базы, а не на единственном экземпляре.

3. Скопируйте содержимое `schema.prisma` в `apps/api/prisma/schema.prisma` (предварительно сохраните старый файл).

4. Скопируйте каталог миграции в `apps/api/prisma/migrations/`.

5. Проверьте Prisma-схему:

```powershell
cd apps/api
npx.cmd prisma validate
npx.cmd prisma generate
```

6. Если проект использует Prisma Migrate и миграции в репозитории согласованы, применяйте через:

```powershell
npx.cmd prisma migrate deploy
```

Не запускайте `migrate reset`.

## Проверка после применения

```powershell
docker exec prometey-postgres psql -U prometey -d prometey -c "SELECT conname, convalidated FROM pg_constraint WHERE conname IN ('zones_siteId_parentId_fkey','integration_connections_organizationId_siteId_fkey','devices_organizationId_siteId_fkey','devices_siteId_zoneId_fkey','devices_zoneId_heatingCircuitId_fkey','devices_organizationId_integrationConnectionId_fkey','device_channels_organizationId_deviceId_fkey','channel_thresholds_organizationId_channelId_fkey') ORDER BY conname;"
```

Ожидается 8 строк, у каждой `convalidated = t`.

## Ограничение

Дополнительные составные ограничения в SQL намеренно не моделируются как Prisma relations: текущие Prisma relations продолжают использовать исходные одноколоночные FK, а PostgreSQL дополнительно обеспечивает проверку согласованности составных пар. Не запускайте `prisma db pull` без необходимости: он может изменить представление схемы. Следующую миграцию сначала сверяйте с фактической базой.

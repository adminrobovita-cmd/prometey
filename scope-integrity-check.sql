SELECT 'user_zone_access: membership/user mismatch' AS issue, uza."id"::text AS record_id
FROM "user_zone_access" uza
JOIN "organization_memberships" m ON m."id" = uza."membershipId"
WHERE uza."userId" <> m."userId"

UNION ALL

SELECT 'user_zone_access: zone organization mismatch', uza."id"::text
FROM "user_zone_access" uza
JOIN "organization_memberships" m ON m."id" = uza."membershipId"
JOIN "zones" z ON z."id" = uza."zoneId"
JOIN "sites" s ON s."id" = z."siteId"
WHERE m."organizationId" <> s."organizationId"

UNION ALL

SELECT 'rfid_cards: user organization mismatch', c."id"::text
FROM "rfid_cards" c
JOIN "organization_memberships" m
  ON m."organizationId" = c."organizationId"
 AND m."userId" = c."userId"
WHERE c."userId" IS NOT NULL
  AND m."id" IS NULL

UNION ALL

SELECT 'inspection_rules: zone organization mismatch', r."id"::text
FROM "inspection_rules" r
JOIN "zones" z ON z."id" = r."zoneId"
JOIN "sites" s ON s."id" = z."siteId"
WHERE r."organizationId" <> s."organizationId"

UNION ALL

SELECT 'inspections: rule/zone mismatch', i."id"::text
FROM "inspections" i
JOIN "inspection_rules" r ON r."id" = i."ruleId"
WHERE i."zoneId" <> r."zoneId"

UNION ALL

SELECT 'inspections: reader/zone mismatch', i."id"::text
FROM "inspections" i
JOIN "rfid_readers" rr ON rr."id" = i."readerId"
JOIN "devices" d ON d."id" = rr."deviceId"
WHERE i."readerId" IS NOT NULL
  AND i."zoneId" <> d."zoneId"

UNION ALL

SELECT 'monitoring_events: channel organization mismatch', e."id"::text
FROM "monitoring_events" e
JOIN "device_channels" c ON c."id" = e."channelId"
WHERE e."channelId" IS NOT NULL
  AND e."organizationId" <> c."organizationId"

UNION ALL

SELECT 'monitoring_events: channel/zone mismatch', e."id"::text
FROM "monitoring_events" e
JOIN "device_channels" c ON c."id" = e."channelId"
JOIN "devices" d ON d."id" = c."deviceId"
WHERE e."channelId" IS NOT NULL
  AND e."zoneId" IS NOT NULL
  AND e."zoneId" <> d."zoneId"

UNION ALL

SELECT 'monitoring_events: zone organization mismatch', e."id"::text
FROM "monitoring_events" e
JOIN "zones" z ON z."id" = e."zoneId"
JOIN "sites" s ON s."id" = z."siteId"
WHERE e."zoneId" IS NOT NULL
  AND e."organizationId" <> s."organizationId"

UNION ALL

SELECT 'notification_deliveries: event organization mismatch', n."id"::text
FROM "notification_deliveries" n
JOIN "monitoring_events" e ON e."id" = n."eventId"
WHERE n."eventId" IS NOT NULL
  AND n."organizationId" <> e."organizationId"

UNION ALL

SELECT 'notification_deliveries: user organization mismatch', n."id"::text
FROM "notification_deliveries" n
LEFT JOIN "organization_memberships" m
  ON m."organizationId" = n."organizationId"
 AND m."userId" = n."userId"
WHERE m."id" IS NULL;

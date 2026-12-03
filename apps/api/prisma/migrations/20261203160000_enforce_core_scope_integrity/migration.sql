-- ПРОМЕТЕЙ: enforce tenant/site consistency for the core object hierarchy.
-- Existing single-column foreign keys are intentionally retained. These additional
-- composite foreign keys enforce that related records belong to the same parent scope.
--
-- Apply only after running the preflight integrity queries and confirming zero rows.
-- PostgreSQL 16 supports column-list SET NULL for optional composite references.

-- 1. Candidate keys required by composite foreign keys.
CREATE UNIQUE INDEX "sites_organizationId_id_key"
  ON "sites" ("organizationId", "id");

CREATE UNIQUE INDEX "zones_siteId_id_key"
  ON "zones" ("siteId", "id");

CREATE UNIQUE INDEX "heating_circuits_zoneId_id_key"
  ON "heating_circuits" ("zoneId", "id");

CREATE UNIQUE INDEX "integration_connections_organizationId_id_key"
  ON "integration_connections" ("organizationId", "id");

CREATE UNIQUE INDEX "devices_organizationId_id_key"
  ON "devices" ("organizationId", "id");

CREATE UNIQUE INDEX "device_channels_organizationId_id_key"
  ON "device_channels" ("organizationId", "id");

-- 2. Zone hierarchy: a parent zone must belong to the same site.
ALTER TABLE "zones"
  ADD CONSTRAINT "zones_siteId_parentId_fkey"
  FOREIGN KEY ("siteId", "parentId")
  REFERENCES "zones" ("siteId", "id")
  ON DELETE RESTRICT ON UPDATE CASCADE
  NOT VALID;

-- 3. An integration connection's optional site must belong to its organization.
-- Only siteId is nulled when the site is deleted.
ALTER TABLE "integration_connections"
  ADD CONSTRAINT "integration_connections_organizationId_siteId_fkey"
  FOREIGN KEY ("organizationId", "siteId")
  REFERENCES "sites" ("organizationId", "id")
  ON DELETE SET NULL ("siteId") ON UPDATE CASCADE
  NOT VALID;

-- 4. Device must use a site owned by its organization.
ALTER TABLE "devices"
  ADD CONSTRAINT "devices_organizationId_siteId_fkey"
  FOREIGN KEY ("organizationId", "siteId")
  REFERENCES "sites" ("organizationId", "id")
  ON DELETE RESTRICT ON UPDATE CASCADE
  NOT VALID;

-- 5. Device's zone must be located at the device's site.
ALTER TABLE "devices"
  ADD CONSTRAINT "devices_siteId_zoneId_fkey"
  FOREIGN KEY ("siteId", "zoneId")
  REFERENCES "zones" ("siteId", "id")
  ON DELETE RESTRICT ON UPDATE CASCADE
  NOT VALID;

-- 6. Optional heating circuit must belong to the device's zone.
-- Only heatingCircuitId is nulled on circuit deletion; zoneId remains intact.
ALTER TABLE "devices"
  ADD CONSTRAINT "devices_zoneId_heatingCircuitId_fkey"
  FOREIGN KEY ("zoneId", "heatingCircuitId")
  REFERENCES "heating_circuits" ("zoneId", "id")
  ON DELETE SET NULL ("heatingCircuitId") ON UPDATE CASCADE
  NOT VALID;

-- 7. Optional integration connection must belong to the device's organization.
-- Only integrationConnectionId is nulled on connection deletion.
ALTER TABLE "devices"
  ADD CONSTRAINT "devices_organizationId_integrationConnectionId_fkey"
  FOREIGN KEY ("organizationId", "integrationConnectionId")
  REFERENCES "integration_connections" ("organizationId", "id")
  ON DELETE SET NULL ("integrationConnectionId") ON UPDATE CASCADE
  NOT VALID;

-- 8. A channel's organization must match its device's organization.
ALTER TABLE "device_channels"
  ADD CONSTRAINT "device_channels_organizationId_deviceId_fkey"
  FOREIGN KEY ("organizationId", "deviceId")
  REFERENCES "devices" ("organizationId", "id")
  ON DELETE CASCADE ON UPDATE CASCADE
  NOT VALID;

-- Validate after adding constraints. If validation fails, the transaction should
-- be rolled back and the offending rows investigated; do not delete data blindly.
ALTER TABLE "zones"
  VALIDATE CONSTRAINT "zones_siteId_parentId_fkey";
ALTER TABLE "integration_connections"
  VALIDATE CONSTRAINT "integration_connections_organizationId_siteId_fkey";
ALTER TABLE "devices"
  VALIDATE CONSTRAINT "devices_organizationId_siteId_fkey";
ALTER TABLE "devices"
  VALIDATE CONSTRAINT "devices_siteId_zoneId_fkey";
ALTER TABLE "devices"
  VALIDATE CONSTRAINT "devices_zoneId_heatingCircuitId_fkey";
ALTER TABLE "devices"
  VALIDATE CONSTRAINT "devices_organizationId_integrationConnectionId_fkey";
ALTER TABLE "device_channels"
  VALIDATE CONSTRAINT "device_channels_organizationId_deviceId_fkey";

-- 9. Threshold organization must match the organization of its channel.
ALTER TABLE "channel_thresholds"
  ADD CONSTRAINT "channel_thresholds_organizationId_channelId_fkey"
  FOREIGN KEY ("organizationId", "channelId")
  REFERENCES "device_channels" ("organizationId", "id")
  ON DELETE CASCADE ON UPDATE CASCADE
  NOT VALID;

ALTER TABLE "channel_thresholds"
  VALIDATE CONSTRAINT "channel_thresholds_organizationId_channelId_fkey";

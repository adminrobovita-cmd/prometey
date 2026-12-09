-- PROMETHEUS: access, inspections, monitoring events and notification integrity.
-- PostgreSQL 16.
--
-- IMPORTANT:
-- This file replaces the not-yet-deployed migration
-- 20261209100000_enforce_access_and_events_integrity.
-- Do not apply it as an additional migration after the old version.
--
-- Existing scope rows are checked by the preflight queries before deployment.
-- Scope-changing updates on parent records are rejected while dependent records
-- exist. Child-side checks lock the referenced rows FOR UPDATE so concurrent
-- parent changes serialize with child inserts/updates.
--
-- Membership isActive is intentionally not enforced here. Historical records
-- remain valid after deactivation. Deleting a membership follows the explicit
-- FK actions below; notification deliveries are historical records and are not
-- deleted merely because a membership is removed.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Candidate keys required by composite foreign keys
-- ---------------------------------------------------------------------------

CREATE UNIQUE INDEX "organization_memberships_id_userId_key"
  ON "organization_memberships" ("id", "userId");

CREATE UNIQUE INDEX "inspection_rules_id_zoneId_key"
  ON "inspection_rules" ("id", "zoneId");

CREATE UNIQUE INDEX "monitoring_events_organizationId_id_key"
  ON "monitoring_events" ("organizationId", "id");

-- ---------------------------------------------------------------------------
-- 2. Declarative same-parent / same-organization relationships
-- ---------------------------------------------------------------------------

ALTER TABLE "user_zone_access"
  ADD CONSTRAINT "user_zone_access_membershipId_userId_fkey"
  FOREIGN KEY ("membershipId", "userId")
  REFERENCES "organization_memberships" ("id", "userId")
  ON DELETE CASCADE ON UPDATE CASCADE
  NOT VALID;

ALTER TABLE "rfid_cards"
  ADD CONSTRAINT "rfid_cards_organizationId_userId_fkey"
  FOREIGN KEY ("organizationId", "userId")
  REFERENCES "organization_memberships" ("organizationId", "userId")
  ON DELETE SET NULL ("userId") ON UPDATE CASCADE
  NOT VALID;

ALTER TABLE "inspections"
  ADD CONSTRAINT "inspections_ruleId_zoneId_fkey"
  FOREIGN KEY ("ruleId", "zoneId")
  REFERENCES "inspection_rules" ("id", "zoneId")
  ON DELETE RESTRICT ON UPDATE CASCADE
  NOT VALID;

ALTER TABLE "monitoring_events"
  ADD CONSTRAINT "monitoring_events_organizationId_channelId_fkey"
  FOREIGN KEY ("organizationId", "channelId")
  REFERENCES "device_channels" ("organizationId", "id")
  ON DELETE SET NULL ("channelId") ON UPDATE CASCADE
  NOT VALID;

ALTER TABLE "monitoring_events"
  ADD CONSTRAINT "monitoring_events_organizationId_acknowledgedByUserId_fkey"
  FOREIGN KEY ("organizationId", "acknowledgedByUserId")
  REFERENCES "organization_memberships" ("organizationId", "userId")
  ON DELETE SET NULL ("acknowledgedByUserId") ON UPDATE CASCADE
  NOT VALID;

ALTER TABLE "notification_deliveries"
  ADD CONSTRAINT "notification_deliveries_organizationId_eventId_fkey"
  FOREIGN KEY ("organizationId", "eventId")
  REFERENCES "monitoring_events" ("organizationId", "id")
  ON DELETE SET NULL ("eventId") ON UPDATE CASCADE
  NOT VALID;

-- ---------------------------------------------------------------------------
-- 3. Child-side checks. Lock referenced rows to serialize with scope changes.
--    PostgreSQL may abort one transaction on a deadlock; that is safe and must
--    be retried by the application. It must never silently accept bad scope.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION "prometey_check_user_zone_access_scope"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_membership_org uuid;
  v_zone_site_id uuid;
  v_zone_org uuid;
BEGIN
  SELECT m."organizationId"
    INTO v_membership_org
  FROM "organization_memberships" m
  WHERE m."id" = NEW."membershipId"
    AND m."userId" = NEW."userId"
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'UserZoneAccess membershipId/userId pair does not identify a membership'
      USING ERRCODE = '23503';
  END IF;

  SELECT z."siteId"
    INTO v_zone_site_id
  FROM "zones" z
  WHERE z."id" = NEW."zoneId"
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'UserZoneAccess zoneId does not identify a zone'
      USING ERRCODE = '23503';
  END IF;

  SELECT s."organizationId"
    INTO v_zone_org
  FROM "sites" s
  WHERE s."id" = v_zone_site_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'UserZoneAccess zone site does not identify a site'
      USING ERRCODE = '23503';
  END IF;

  IF v_membership_org IS DISTINCT FROM v_zone_org THEN
    RAISE EXCEPTION 'UserZoneAccess zone must belong to the membership organization'
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER "user_zone_access_scope_integrity"
BEFORE INSERT OR UPDATE OF "membershipId", "userId", "zoneId"
ON "user_zone_access"
FOR EACH ROW
EXECUTE FUNCTION "prometey_check_user_zone_access_scope"();

CREATE OR REPLACE FUNCTION "prometey_check_inspection_rule_scope"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_zone_site_id uuid;
  v_zone_org uuid;
BEGIN
  SELECT z."siteId"
    INTO v_zone_site_id
  FROM "zones" z
  WHERE z."id" = NEW."zoneId"
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'InspectionRule zoneId does not identify a zone'
      USING ERRCODE = '23503';
  END IF;

  SELECT s."organizationId"
    INTO v_zone_org
  FROM "sites" s
  WHERE s."id" = v_zone_site_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'InspectionRule zone site does not identify a site'
      USING ERRCODE = '23503';
  END IF;

  IF v_zone_org IS DISTINCT FROM NEW."organizationId" THEN
    RAISE EXCEPTION 'InspectionRule zone must belong to the rule organization'
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER "inspection_rules_scope_integrity"
BEFORE INSERT OR UPDATE OF "organizationId", "zoneId"
ON "inspection_rules"
FOR EACH ROW
EXECUTE FUNCTION "prometey_check_inspection_rule_scope"();

CREATE OR REPLACE FUNCTION "prometey_check_inspection_scope"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_rule_org_id uuid;
  v_rule_zone_id uuid;
  v_reader_device_id uuid;
  v_reader_zone_id uuid;
  v_reader_org_id uuid;
BEGIN
  SELECT r."organizationId", r."zoneId"
    INTO v_rule_org_id, v_rule_zone_id
  FROM "inspection_rules" r
  WHERE r."id" = NEW."ruleId"
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Inspection ruleId does not identify an inspection rule'
      USING ERRCODE = '23503';
  END IF;

  IF NEW."zoneId" IS DISTINCT FROM v_rule_zone_id THEN
    RAISE EXCEPTION 'Inspection zoneId must match the inspection rule zoneId'
      USING ERRCODE = '23514';
  END IF;

  IF NEW."userId" IS NOT NULL THEN
    PERFORM 1
    FROM "organization_memberships" m
    WHERE m."organizationId" = v_rule_org_id
      AND m."userId" = NEW."userId"
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Inspection user must belong to the inspection rule organization'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  IF NEW."readerId" IS NOT NULL THEN
    SELECT rr."deviceId"
      INTO v_reader_device_id
    FROM "rfid_readers" rr
    WHERE rr."id" = NEW."readerId"
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Inspection readerId does not identify a reader'
        USING ERRCODE = '23503';
    END IF;

    SELECT d."zoneId", d."organizationId"
      INTO v_reader_zone_id, v_reader_org_id
    FROM "devices" d
    WHERE d."id" = v_reader_device_id
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Inspection reader device does not exist'
        USING ERRCODE = '23503';
    END IF;

    IF v_reader_zone_id IS DISTINCT FROM NEW."zoneId"
       OR v_reader_org_id IS DISTINCT FROM v_rule_org_id THEN
      RAISE EXCEPTION 'Inspection reader device must belong to the inspection zone and organization'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER "inspections_scope_integrity"
BEFORE INSERT OR UPDATE OF "ruleId", "zoneId", "userId", "readerId"
ON "inspections"
FOR EACH ROW
EXECUTE FUNCTION "prometey_check_inspection_scope"();

CREATE OR REPLACE FUNCTION "prometey_check_monitoring_event_scope"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_zone_site_id uuid;
  v_zone_org uuid;
  v_channel_device_id uuid;
  v_channel_org uuid;
  v_channel_zone_id uuid;
BEGIN
  IF NEW."zoneId" IS NOT NULL THEN
    SELECT z."siteId"
      INTO v_zone_site_id
    FROM "zones" z
    WHERE z."id" = NEW."zoneId"
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'MonitoringEvent zoneId does not identify a zone'
        USING ERRCODE = '23503';
    END IF;

    SELECT s."organizationId"
      INTO v_zone_org
    FROM "sites" s
    WHERE s."id" = v_zone_site_id
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'MonitoringEvent zone site does not identify a site'
        USING ERRCODE = '23503';
    END IF;

    IF v_zone_org IS DISTINCT FROM NEW."organizationId" THEN
      RAISE EXCEPTION 'MonitoringEvent zone must belong to the event organization'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  IF NEW."channelId" IS NOT NULL THEN
    SELECT c."deviceId", c."organizationId"
      INTO v_channel_device_id, v_channel_org
    FROM "device_channels" c
    WHERE c."id" = NEW."channelId"
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'MonitoringEvent channel does not exist'
        USING ERRCODE = '23503';
    END IF;

    IF v_channel_org IS DISTINCT FROM NEW."organizationId" THEN
      RAISE EXCEPTION 'MonitoringEvent channel must belong to the event organization'
        USING ERRCODE = '23514';
    END IF;

    SELECT d."zoneId"
      INTO v_channel_zone_id
    FROM "devices" d
    WHERE d."id" = v_channel_device_id
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'MonitoringEvent channel device does not exist'
        USING ERRCODE = '23503';
    END IF;

    IF NEW."zoneId" IS NOT NULL
       AND v_channel_zone_id IS DISTINCT FROM NEW."zoneId" THEN
      RAISE EXCEPTION 'MonitoringEvent channel device must belong to the event zone'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  IF NEW."acknowledgedByUserId" IS NOT NULL THEN
    PERFORM 1
    FROM "organization_memberships" m
    WHERE m."organizationId" = NEW."organizationId"
      AND m."userId" = NEW."acknowledgedByUserId"
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'MonitoringEvent acknowledging user must belong to the event organization'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER "monitoring_events_scope_integrity"
BEFORE INSERT OR UPDATE OF "organizationId", "zoneId", "channelId", "acknowledgedByUserId"
ON "monitoring_events"
FOR EACH ROW
EXECUTE FUNCTION "prometey_check_monitoring_event_scope"();

CREATE OR REPLACE FUNCTION "prometey_check_notification_delivery_scope"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  PERFORM 1
  FROM "organization_memberships" m
  WHERE m."organizationId" = NEW."organizationId"
    AND m."userId" = NEW."userId"
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'NotificationDelivery user must belong to the delivery organization'
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER "notification_deliveries_scope_integrity"
BEFORE INSERT OR UPDATE OF "organizationId", "userId"
ON "notification_deliveries"
FOR EACH ROW
EXECUTE FUNCTION "prometey_check_notification_delivery_scope"();

-- ---------------------------------------------------------------------------
-- 4. Parent-side guards.
--    Scope changes are rejected while dependent rows exist. This closes the
--    reverse direction that child-only triggers cannot protect.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION "prometey_guard_site_organization_change"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW."organizationId" IS DISTINCT FROM OLD."organizationId" THEN
    IF EXISTS (SELECT 1 FROM "zones" z WHERE z."siteId" = OLD."id")
       OR EXISTS (SELECT 1 FROM "devices" d WHERE d."siteId" = OLD."id")
       OR EXISTS (SELECT 1 FROM "integration_connections" c WHERE c."siteId" = OLD."id") THEN
      RAISE EXCEPTION 'Cannot change Site organization while zones, devices or integration connections reference it'
        USING ERRCODE = '23514';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER "sites_scope_change_guard"
BEFORE UPDATE OF "organizationId" ON "sites"
FOR EACH ROW
EXECUTE FUNCTION "prometey_guard_site_organization_change"();

CREATE OR REPLACE FUNCTION "prometey_guard_zone_scope_change"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW."siteId" IS DISTINCT FROM OLD."siteId" THEN
    IF EXISTS (SELECT 1 FROM "zones" z WHERE z."parentId" = OLD."id")
       OR EXISTS (SELECT 1 FROM "devices" d WHERE d."zoneId" = OLD."id")
       OR EXISTS (SELECT 1 FROM "user_zone_access" a WHERE a."zoneId" = OLD."id")
       OR EXISTS (SELECT 1 FROM "inspection_rules" r WHERE r."zoneId" = OLD."id")
       OR EXISTS (SELECT 1 FROM "inspections" i WHERE i."zoneId" = OLD."id")
       OR EXISTS (SELECT 1 FROM "monitoring_events" e WHERE e."zoneId" = OLD."id") THEN
      RAISE EXCEPTION 'Cannot move a zone to another site while dependent records reference it'
        USING ERRCODE = '23514';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER "zones_scope_change_guard"
BEFORE UPDATE OF "siteId" ON "zones"
FOR EACH ROW
EXECUTE FUNCTION "prometey_guard_zone_scope_change"();

CREATE OR REPLACE FUNCTION "prometey_guard_device_scope_change"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW."organizationId" IS DISTINCT FROM OLD."organizationId"
     OR NEW."siteId" IS DISTINCT FROM OLD."siteId"
     OR NEW."zoneId" IS DISTINCT FROM OLD."zoneId" THEN
    IF EXISTS (SELECT 1 FROM "device_channels" c WHERE c."deviceId" = OLD."id")
       OR EXISTS (SELECT 1 FROM "rfid_readers" r WHERE r."deviceId" = OLD."id")
       OR EXISTS (
         SELECT 1
         FROM "device_channels" c
         JOIN "monitoring_events" e ON e."channelId" = c."id"
         WHERE c."deviceId" = OLD."id"
       )
       OR EXISTS (
         SELECT 1
         FROM "rfid_readers" r
         JOIN "inspections" i ON i."readerId" = r."id"
         WHERE r."deviceId" = OLD."id"
       ) THEN
      RAISE EXCEPTION 'Cannot change Device organization/site/zone while channels or RFID readers depend on it'
        USING ERRCODE = '23514';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER "devices_scope_change_guard"
BEFORE UPDATE OF "organizationId", "siteId", "zoneId" ON "devices"
FOR EACH ROW
EXECUTE FUNCTION "prometey_guard_device_scope_change"();

CREATE OR REPLACE FUNCTION "prometey_guard_channel_scope_change"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW."organizationId" IS DISTINCT FROM OLD."organizationId"
     OR NEW."deviceId" IS DISTINCT FROM OLD."deviceId" THEN
    IF EXISTS (SELECT 1 FROM "monitoring_events" e WHERE e."channelId" = OLD."id") THEN
      RAISE EXCEPTION 'Cannot change DeviceChannel organization/device while monitoring events reference it'
        USING ERRCODE = '23514';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER "device_channels_scope_change_guard"
BEFORE UPDATE OF "organizationId", "deviceId" ON "device_channels"
FOR EACH ROW
EXECUTE FUNCTION "prometey_guard_channel_scope_change"();

CREATE OR REPLACE FUNCTION "prometey_guard_reader_device_change"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW."deviceId" IS DISTINCT FROM OLD."deviceId"
     AND EXISTS (SELECT 1 FROM "inspections" i WHERE i."readerId" = OLD."id") THEN
    RAISE EXCEPTION 'Cannot change RFID reader device while inspections reference it'
      USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER "rfid_readers_device_change_guard"
BEFORE UPDATE OF "deviceId" ON "rfid_readers"
FOR EACH ROW
EXECUTE FUNCTION "prometey_guard_reader_device_change"();

CREATE OR REPLACE FUNCTION "prometey_guard_inspection_rule_scope_change"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW."organizationId" IS DISTINCT FROM OLD."organizationId"
     OR NEW."zoneId" IS DISTINCT FROM OLD."zoneId" THEN
    IF EXISTS (SELECT 1 FROM "inspections" i WHERE i."ruleId" = OLD."id") THEN
      RAISE EXCEPTION 'Cannot change InspectionRule organization/zone while inspections reference it'
        USING ERRCODE = '23514';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER "inspection_rules_scope_change_guard"
BEFORE UPDATE OF "organizationId", "zoneId" ON "inspection_rules"
FOR EACH ROW
EXECUTE FUNCTION "prometey_guard_inspection_rule_scope_change"();

CREATE OR REPLACE FUNCTION "prometey_guard_membership_scope_change"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW."organizationId" IS DISTINCT FROM OLD."organizationId"
     OR NEW."userId" IS DISTINCT FROM OLD."userId" THEN
    IF EXISTS (SELECT 1 FROM "user_zone_access" a WHERE a."membershipId" = OLD."id")
       OR EXISTS (
         SELECT 1 FROM "rfid_cards" c
         WHERE c."organizationId" = OLD."organizationId"
           AND c."userId" = OLD."userId"
       )
       OR EXISTS (
         SELECT 1 FROM "monitoring_events" e
         WHERE e."organizationId" = OLD."organizationId"
           AND e."acknowledgedByUserId" = OLD."userId"
       ) THEN
      RAISE EXCEPTION 'Cannot change membership organization/user while access, cards or acknowledged events depend on it'
        USING ERRCODE = '23514';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER "organization_memberships_scope_change_guard"
BEFORE UPDATE OF "organizationId", "userId" ON "organization_memberships"
FOR EACH ROW
EXECUTE FUNCTION "prometey_guard_membership_scope_change"();

-- ---------------------------------------------------------------------------
-- 5. Validate all new foreign keys
-- ---------------------------------------------------------------------------

ALTER TABLE "user_zone_access"
  VALIDATE CONSTRAINT "user_zone_access_membershipId_userId_fkey";

ALTER TABLE "rfid_cards"
  VALIDATE CONSTRAINT "rfid_cards_organizationId_userId_fkey";

ALTER TABLE "inspections"
  VALIDATE CONSTRAINT "inspections_ruleId_zoneId_fkey";

ALTER TABLE "monitoring_events"
  VALIDATE CONSTRAINT "monitoring_events_organizationId_channelId_fkey";

ALTER TABLE "monitoring_events"
  VALIDATE CONSTRAINT "monitoring_events_organizationId_acknowledgedByUserId_fkey";

ALTER TABLE "notification_deliveries"
  VALIDATE CONSTRAINT "notification_deliveries_organizationId_eventId_fkey";

COMMIT;

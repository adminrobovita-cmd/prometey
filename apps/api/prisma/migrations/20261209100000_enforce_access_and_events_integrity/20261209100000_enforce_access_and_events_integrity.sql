-- ПРОМЕТЕЙ: access, inspections, monitoring events and notification integrity.
-- Target: PostgreSQL 16.
-- Apply only after the preflight integrity checks return zero rows.
-- This migration intentionally does not enforce OrganizationMembership.isActive:
-- historical records remain valid when a membership is deactivated or removed.

BEGIN;

-- Candidate keys used by composite foreign keys.
CREATE UNIQUE INDEX "organization_memberships_id_userId_key"
  ON "organization_memberships" ("id", "userId");

CREATE UNIQUE INDEX "inspection_rules_id_zoneId_key"
  ON "inspection_rules" ("id", "zoneId");

CREATE UNIQUE INDEX "monitoring_events_organizationId_id_key"
  ON "monitoring_events" ("organizationId", "id");

-- A zone access row must reference the membership of the same user.
ALTER TABLE "user_zone_access"
  ADD CONSTRAINT "user_zone_access_membershipId_userId_fkey"
  FOREIGN KEY ("membershipId", "userId")
  REFERENCES "organization_memberships" ("id", "userId")
  ON DELETE CASCADE ON UPDATE CASCADE
  NOT VALID;

-- An assigned RFID card user must be a member of the card's organization.
-- If that membership is deleted, preserve the card and unassign its user.
ALTER TABLE "rfid_cards"
  ADD CONSTRAINT "rfid_cards_organizationId_userId_fkey"
  FOREIGN KEY ("organizationId", "userId")
  REFERENCES "organization_memberships" ("organizationId", "userId")
  ON DELETE SET NULL ("userId") ON UPDATE CASCADE
  NOT VALID;

-- An inspection must use the same zone as its inspection rule.
ALTER TABLE "inspections"
  ADD CONSTRAINT "inspections_ruleId_zoneId_fkey"
  FOREIGN KEY ("ruleId", "zoneId")
  REFERENCES "inspection_rules" ("id", "zoneId")
  ON DELETE RESTRICT ON UPDATE CASCADE
  NOT VALID;

-- A monitoring event's channel must belong to the same organization.
-- If the channel is deleted, preserve the event and clear channelId.
ALTER TABLE "monitoring_events"
  ADD CONSTRAINT "monitoring_events_organizationId_channelId_fkey"
  FOREIGN KEY ("organizationId", "channelId")
  REFERENCES "device_channels" ("organizationId", "id")
  ON DELETE SET NULL ("channelId") ON UPDATE CASCADE
  NOT VALID;

-- The acknowledging user must be a member of the event's organization.
-- If membership is deleted, preserve the event and clear the acknowledgement actor.
ALTER TABLE "monitoring_events"
  ADD CONSTRAINT "monitoring_events_organizationId_acknowledgedByUserId_fkey"
  FOREIGN KEY ("organizationId", "acknowledgedByUserId")
  REFERENCES "organization_memberships" ("organizationId", "userId")
  ON DELETE SET NULL ("acknowledgedByUserId") ON UPDATE CASCADE
  NOT VALID;

-- A notification's optional event must belong to the same organization.
-- Preserve the delivery if the event is deleted.
ALTER TABLE "notification_deliveries"
  ADD CONSTRAINT "notification_deliveries_organizationId_eventId_fkey"
  FOREIGN KEY ("organizationId", "eventId")
  REFERENCES "monitoring_events" ("organizationId", "id")
  ON DELETE SET NULL ("eventId") ON UPDATE CASCADE
  NOT VALID;

-- Cross-table checks which cannot be expressed as ordinary/composite FKs
-- because organization or zone ownership is reached through another table.

CREATE OR REPLACE FUNCTION "prometey_check_user_zone_access_scope"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_membership_org uuid;
  v_zone_org uuid;
BEGIN
  SELECT m."organizationId"
    INTO v_membership_org
  FROM "organization_memberships" m
  WHERE m."id" = NEW."membershipId"
    AND m."userId" = NEW."userId";

  IF NOT FOUND THEN
    RAISE EXCEPTION 'UserZoneAccess membershipId/userId pair does not identify a membership'
      USING ERRCODE = '23503';
  END IF;

  SELECT s."organizationId"
    INTO v_zone_org
  FROM "zones" z
  JOIN "sites" s ON s."id" = z."siteId"
  WHERE z."id" = NEW."zoneId";

  IF NOT FOUND THEN
    RAISE EXCEPTION 'UserZoneAccess zoneId does not identify a zone'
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

CREATE OR REPLACE FUNCTION "prometey_check_inspection_scope"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_org_id uuid;
  v_rule_zone_id uuid;
  v_reader_zone_id uuid;
BEGIN
  SELECT r."organizationId", r."zoneId"
    INTO v_org_id, v_rule_zone_id
  FROM "inspection_rules" r
  WHERE r."id" = NEW."ruleId";

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Inspection ruleId does not identify an inspection rule'
      USING ERRCODE = '23503';
  END IF;

  IF NEW."zoneId" IS DISTINCT FROM v_rule_zone_id THEN
    RAISE EXCEPTION 'Inspection zoneId must match the inspection rule zoneId'
      USING ERRCODE = '23514';
  END IF;

  IF NEW."userId" IS NOT NULL AND NOT EXISTS (
    SELECT 1
    FROM "organization_memberships" m
    WHERE m."organizationId" = v_org_id
      AND m."userId" = NEW."userId"
  ) THEN
    RAISE EXCEPTION 'Inspection user must belong to the inspection rule organization'
      USING ERRCODE = '23514';
  END IF;

  IF NEW."readerId" IS NOT NULL THEN
    SELECT d."zoneId"
      INTO v_reader_zone_id
    FROM "rfid_readers" rr
    JOIN "devices" d ON d."id" = rr."deviceId"
    WHERE rr."id" = NEW."readerId";

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Inspection readerId does not identify a reader with a device'
        USING ERRCODE = '23503';
    END IF;

    IF v_reader_zone_id IS DISTINCT FROM NEW."zoneId" THEN
      RAISE EXCEPTION 'Inspection reader device must belong to the inspection zone'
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
  v_zone_org uuid;
  v_channel_zone_id uuid;
BEGIN
  IF NEW."zoneId" IS NOT NULL THEN
    SELECT s."organizationId"
      INTO v_zone_org
    FROM "zones" z
    JOIN "sites" s ON s."id" = z."siteId"
    WHERE z."id" = NEW."zoneId";

    IF NOT FOUND THEN
      RAISE EXCEPTION 'MonitoringEvent zoneId does not identify a zone'
        USING ERRCODE = '23503';
    END IF;

    IF v_zone_org IS DISTINCT FROM NEW."organizationId" THEN
      RAISE EXCEPTION 'MonitoringEvent zone must belong to the event organization'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  IF NEW."channelId" IS NOT NULL AND NEW."zoneId" IS NOT NULL THEN
    SELECT d."zoneId"
      INTO v_channel_zone_id
    FROM "device_channels" c
    JOIN "devices" d ON d."id" = c."deviceId"
    WHERE c."id" = NEW."channelId"
      AND c."organizationId" = NEW."organizationId";

    IF NOT FOUND THEN
      RAISE EXCEPTION 'MonitoringEvent channel does not belong to the event organization'
        USING ERRCODE = '23503';
    END IF;

    IF v_channel_zone_id IS DISTINCT FROM NEW."zoneId" THEN
      RAISE EXCEPTION 'MonitoringEvent channel device must belong to the event zone'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER "monitoring_events_scope_integrity"
BEFORE INSERT OR UPDATE OF "organizationId", "zoneId", "channelId"
ON "monitoring_events"
FOR EACH ROW
EXECUTE FUNCTION "prometey_check_monitoring_event_scope"();

CREATE OR REPLACE FUNCTION "prometey_check_notification_delivery_scope"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM "organization_memberships" m
    WHERE m."organizationId" = NEW."organizationId"
      AND m."userId" = NEW."userId"
  ) THEN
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


-- An inspection rule's organization must match the organization owning its zone.
CREATE OR REPLACE FUNCTION "prometey_check_inspection_rule_scope"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_zone_org uuid;
BEGIN
  SELECT s."organizationId"
    INTO v_zone_org
  FROM "zones" z
  JOIN "sites" s ON s."id" = z."siteId"
  WHERE z."id" = NEW."zoneId";

  IF NOT FOUND THEN
    RAISE EXCEPTION 'InspectionRule zoneId does not identify a zone'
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

-- Validate every new foreign key after installation.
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

export type TelemetryQuality = 'GOOD' | 'UNCERTAIN' | 'BAD';

export interface TelemetryMeasurementDto {
  channel_code: string;
  value: number | boolean;
  unit: string | null;
  quality?: TelemetryQuality;
}

export interface TelemetryMessageDto {
  schema_version: '1.0';
  message_id: string;
  device_code: string;
  sent_at: string;
  measurements: TelemetryMeasurementDto[];
}

export interface AcceptedMeasurement {
  channelCode: string;
  recordedAt: Date;
  value: number | boolean;
  quality: TelemetryQuality;
  sourceMessageId: string;
}

import { createHash } from 'node:crypto';
import { BadRequestException, Injectable, UnauthorizedException } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';
import { TelemetryMessageDto, TelemetryQuality } from './telemetry.types';

const ALLOWED_QUALITIES = new Set<TelemetryQuality>(['GOOD', 'UNCERTAIN', 'BAD']);
const MAX_SENT_AT_SKEW_MS = 40 * 60 * 1000;

@Injectable()
export class TelemetryService {
  constructor(private readonly prisma: PrismaService) {}

  async receive(token: string, input: TelemetryMessageDto) {
    this.validateMessage(input);
    const now = new Date();
    const secretHash = createHash('sha256').update(token, 'utf8').digest('hex');

    const credential = await this.prisma.deviceCredential.findFirst({
      where: {
        secretHash,
        revokedAt: null,
        OR: [{ expiresAt: null }, { expiresAt: { gt: now } }],
      },
      select: { id: true, deviceId: true },
    });

    if (!credential) {
      throw new UnauthorizedException('Недействительный токен устройства');
    }

    return this.processDeviceTelemetry(credential.deviceId, input, credential.id);
  }

  // deviceId берётся из MQTT-топика. Доверие к нему обеспечивается ACL Mosquitto.
  async receiveFromMqtt(deviceId: string, input: TelemetryMessageDto) {
    this.validateMessage(input);
    return this.processDeviceTelemetry(deviceId, input);
  }

  private async processDeviceTelemetry(deviceId: string, input: TelemetryMessageDto, credentialId?: string) {
    const now = new Date();
    const device = await this.prisma.device.findUnique({
      where: { id: deviceId },
      include: { channels: { where: { isActive: true } } },
    });

    if (!device || !device.isActive) {
      throw new UnauthorizedException('Устройство не найдено или отключено');
    }
    if (device.code !== input.device_code) {
      throw new UnauthorizedException('device_code не соответствует устройству из MQTT-топика');
    }

    const channelsByCode = new Map(device.channels.map(channel => [channel.code, channel]));
    const seenCodes = new Set<string>();
    const rows: Array<{
      channelId: string;
      recordedAt: Date;
      numberValue?: number;
      booleanValue?: boolean;
      quality: TelemetryQuality;
      sourceMessageId: string;
    }> = [];

    for (const measurement of input.measurements) {
      if (seenCodes.has(measurement.channel_code)) {
        throw new BadRequestException(`Канал ${measurement.channel_code} повторяется в одном сообщении`);
      }
      seenCodes.add(measurement.channel_code);
      const channel = channelsByCode.get(measurement.channel_code);
      if (!channel) throw new BadRequestException(`Неизвестный или неактивный канал: ${measurement.channel_code}`);

      if (channel.dataType === 'NUMBER') {
        if (typeof measurement.value !== 'number' || !Number.isFinite(measurement.value) ||
            Math.abs(measurement.value) >= 1_000_000_000_000) {
          throw new BadRequestException(`Канал ${channel.code} ожидает числовое значение`);
        }
      } else if (typeof measurement.value !== 'boolean') {
        throw new BadRequestException(`Канал ${channel.code} ожидает true или false`);
      }

      if (measurement.unit !== (channel.unit ?? null)) {
        throw new BadRequestException(`Неверная единица измерения для ${channel.code}: ожидалась ${channel.unit}`);
      }
      const quality = measurement.quality ?? 'GOOD';
      if (!ALLOWED_QUALITIES.has(quality)) {
        throw new BadRequestException(`Недопустимое качество данных для ${channel.code}`);
      }

      rows.push({
        channelId: channel.id,
        recordedAt: new Date(input.sent_at),
        ...(typeof measurement.value === 'number'
          ? { numberValue: measurement.value }
          : { booleanValue: measurement.value }),
        quality,
        sourceMessageId: input.message_id,
      });
    }

    const saved = await this.prisma.$transaction(async tx => {
      const inserted = await tx.telemetryRecord.createMany({ data: rows, skipDuplicates: true });
      if (credentialId) {
        await tx.deviceCredential.update({ where: { id: credentialId }, data: { lastUsedAt: now } });
      }
      await tx.device.update({
        where: { id: device.id },
        data: { lastSeenAt: now, status: 'ONLINE' },
      });
      if (device.status !== 'ONLINE') {
        await tx.deviceStatusHistory.create({
          data: {
            deviceId: device.id,
            status: 'ONLINE',
            reason: credentialId ? 'Получена телеметрия по HTTP' : 'Получена телеметрия по MQTT',
          },
        });
      }
      return inserted.count;
    });

    return {
      status: 'accepted',
      transport: credentialId ? 'http' : 'mqtt',
      device_code: device.code,
      message_id: input.message_id,
      received_at: now.toISOString(),
      measurements_received: input.measurements.length,
      measurements_saved: saved,
      duplicates_skipped: input.measurements.length - saved,
    };
  }

  private validateMessage(input: TelemetryMessageDto): void {
    if (!input || typeof input !== 'object' || Array.isArray(input)) {
      throw new BadRequestException('Тело запроса должно быть JSON-объектом');
    }
    if (input.schema_version !== '1.0') throw new BadRequestException('Неподдерживаемая schema_version');
    if (typeof input.message_id !== 'string' || input.message_id.length < 1 || input.message_id.length > 160) {
      throw new BadRequestException('message_id должен содержать 1–160 символов');
    }
    if (typeof input.device_code !== 'string' || input.device_code.length < 1 || input.device_code.length > 100) {
      throw new BadRequestException('Некорректный device_code');
    }
    if (typeof input.sent_at !== 'string' || !/(Z|[+-]\d{2}:\d{2})$/i.test(input.sent_at) ||
        Number.isNaN(Date.parse(input.sent_at))) {
      throw new BadRequestException('sent_at должен быть датой ISO 8601 с часовым поясом');
    }
    if (Math.abs(Date.now() - Date.parse(input.sent_at)) > MAX_SENT_AT_SKEW_MS) {
      throw new BadRequestException('sent_at должен быть в пределах 40 минут от текущего времени');
    }
    if (!Array.isArray(input.measurements) || input.measurements.length < 1 || input.measurements.length > 100) {
      throw new BadRequestException('measurements должен содержать от 1 до 100 измерений');
    }
    for (const item of input.measurements) {
      if (!item || typeof item !== 'object' || typeof item.channel_code !== 'string' ||
          item.channel_code.length < 1 || item.channel_code.length > 100) {
        throw new BadRequestException('Некорректный channel_code');
      }
      if (item.unit !== null && item.unit !== undefined &&
          (typeof item.unit !== 'string' || item.unit.length > 30)) {
        throw new BadRequestException('Некорректная unit');
      }
    }
  }
}

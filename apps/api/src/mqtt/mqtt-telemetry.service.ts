import {
  Injectable,
  Logger,
  OnModuleDestroy,
  OnModuleInit,
} from '@nestjs/common';
import { connect, type MqttClient } from 'mqtt';
import { PrismaService } from '../prisma/prisma.service';

interface MeasurementInput {
  channel_code: string;
  value: number | boolean;
  unit?: string | null;
  quality?: 'GOOD' | 'UNCERTAIN' | 'BAD';
}

interface MessageInput {
  schema_version: string;
  message_id: string;
  device_code: string;
  sent_at: string;
  measurements: MeasurementInput[];
}

@Injectable()
export class MqttTelemetryService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(MqttTelemetryService.name);
  private client?: MqttClient;

  constructor(private readonly prisma: PrismaService) {}

  onModuleInit(): void {
    const url = process.env.MQTT_URL ?? 'mqtt://127.0.0.1:1883';
    const topic = process.env.MQTT_TOPIC ?? 'prometey/telemetry/#';
    this.client = connect(url, { reconnectPeriod: 3000, connectTimeout: 10000 });
    this.client.on('connect', () => {
      this.logger.log(`Подключено к MQTT ${url}; подписка ${topic}`);
      this.client?.subscribe(topic, (error) => {
        if (error) this.logger.error(`Ошибка подписки MQTT: ${error.message}`);
      });
    });
    this.client.on('reconnect', () =>
      this.logger.warn('Повторное подключение к MQTT…'),
    );
    this.client.on('error', (error) =>
      this.logger.error(`MQTT: ${error.message}`),
    );
    this.client.on('message', (topicName, payload) => {
      void this.handleMessage(topicName, payload.toString()).catch((error) => {
        const message = error instanceof Error ? error.message : String(error);
        this.logger.error(`Сообщение ${topicName} отклонено: ${message}`);
      });
    });
  }

  async onModuleDestroy(): Promise<void> {
    if (this.client)
      await new Promise<void>((resolve) =>
        this.client?.end(false, {}, () => resolve()),
      );
  }

  private async handleMessage(topic: string, raw: string): Promise<void> {
    let input: MessageInput;
    try {
      input = JSON.parse(raw) as MessageInput;
    } catch {
      throw new Error('Некорректный JSON');
    }

    this.validate(input);

    const topicDeviceCode = topic.split('/').filter(Boolean).at(-1);
    if (topicDeviceCode && topicDeviceCode !== input.device_code) {
      throw new Error(
        'device_code в JSON не совпадает с кодом устройства в MQTT topic',
      );
    }

    const device = await this.prisma.device.findFirst({
      where: { code: input.device_code, isActive: true },
      include: { channels: { where: { isActive: true } } },
    });
    if (!device)
      throw new Error(`Активное устройство ${input.device_code} не найдено`);

    const channels = new Map(device.channels.map((channel) => [channel.code, channel]));
    const seen = new Set<string>();
    const recordedAt = new Date(input.sent_at);

    const rows = input.measurements.map((measurement) => {
      if (seen.has(measurement.channel_code))
        throw new Error(`Канал ${measurement.channel_code} повторяется`);
      seen.add(measurement.channel_code);

      const channel = channels.get(measurement.channel_code);
      if (!channel)
        throw new Error(`Неизвестный или неактивный канал: ${measurement.channel_code}`);

      if (channel.dataType === 'NUMBER') {
        if (
          typeof measurement.value !== 'number' ||
          !Number.isFinite(measurement.value)
        ) {
          throw new Error(`Канал ${channel.code} ожидает число`);
        }
      } else if (typeof measurement.value !== 'boolean') {
        throw new Error(`Канал ${channel.code} ожидает true/false`);
      }

      if ((measurement.unit ?? null) !== (channel.unit ?? null)) {
        throw new Error(
          `Для ${channel.code} ожидалась единица ${channel.unit ?? 'без единицы'}`,
        );
      }

      const quality = measurement.quality ?? 'GOOD';
      if (!['GOOD', 'UNCERTAIN', 'BAD'].includes(quality))
        throw new Error(`Недопустимое quality для ${channel.code}`);

      return {
        channelId: channel.id,
        recordedAt,
        ...(typeof measurement.value === 'number'
          ? { numberValue: measurement.value }
          : { booleanValue: measurement.value }),
        quality,
        sourceMessageId: input.message_id,
      };
    });

    const now = new Date();
    await this.prisma.$transaction(async (tx) => {
      await tx.telemetryRecord.createMany({ data: rows, skipDuplicates: true });
      await tx.device.update({
        where: { id: device.id },
        data: { lastSeenAt: now, status: 'ONLINE' },
      });
      if (device.status !== 'ONLINE') {
        await tx.deviceStatusHistory.create({
          data: {
            deviceId: device.id,
            status: 'ONLINE',
            reason: 'Получена телеметрия по MQTT',
          },
        });
      }
    });

    this.logger.log(
      `Сохранено MQTT-сообщение ${input.message_id} от ${input.device_code}: ${rows.length} измерений`,
    );
  }

  private validate(input: MessageInput): void {
    if (!input || typeof input !== 'object' || input.schema_version !== '1.0')
      throw new Error('schema_version должна быть 1.0');
    if (
      typeof input.message_id !== 'string' ||
      !input.message_id.trim() ||
      input.message_id.length > 160
    )
      throw new Error('Некорректный message_id');
    if (
      typeof input.device_code !== 'string' ||
      !input.device_code.trim() ||
      input.device_code.length > 100
    )
      throw new Error('Некорректный device_code');
    if (
      typeof input.sent_at !== 'string' ||
      !/(Z|[+-]\d{2}:\d{2})$/i.test(input.sent_at) ||
      Number.isNaN(Date.parse(input.sent_at))
    )
      throw new Error('sent_at должен быть ISO 8601 с часовым поясом');
    if (
      !Array.isArray(input.measurements) ||
      input.measurements.length < 1 ||
      input.measurements.length > 100
    )
      throw new Error('Нужно передать от 1 до 100 measurements');

    for (const item of input.measurements) {
      if (!item || typeof item.channel_code !== 'string' || !item.channel_code.trim())
        throw new Error('Некорректный channel_code');
      if (
        item.unit !== undefined &&
        item.unit !== null &&
        typeof item.unit !== 'string'
      )
        throw new Error('unit должна быть строкой или null');
      if (typeof item.value !== 'number' && typeof item.value !== 'boolean')
        throw new Error(`Некорректное значение канала ${item.channel_code}`);
    }
  }
}

import { Injectable, Logger, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import mqtt, { MqttClient } from 'mqtt';
import { TelemetryMessageDto } from '../telemetry/telemetry.types';
import { TelemetryService } from '../telemetry/telemetry.service';

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

@Injectable()
export class MqttService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(MqttService.name);
  private client?: MqttClient;

  constructor(private readonly telemetry: TelemetryService) {}

  onModuleInit() {
    const url = process.env.MQTT_URL;
    if (!url) {
      this.logger.warn('MQTT_URL не задан. MQTT отключён; HTTP API продолжает работать.');
      return;
    }
    const username = process.env.MQTT_USERNAME;
    const password = process.env.MQTT_PASSWORD;
    if (!username || !password) {
      this.logger.error('Для MQTT заданы не все параметры авторизации.');
      return;
    }

    const topic = process.env.MQTT_TELEMETRY_TOPIC ?? 'prometey/v1/devices/+/telemetry';
    this.client = mqtt.connect(url, {
      username, password, reconnectPeriod: 5000, connectTimeout: 10000, clean: true,
    });

    this.client.on('connect', () => {
      this.logger.log(`Подключено к MQTT: ${url}`);
      this.client?.subscribe(topic, { qos: 1 }, error => {
        if (error) this.logger.error(`Ошибка подписки ${topic}: ${error.message}`);
        else this.logger.log(`Подписка активна: ${topic}, QoS 1`);
      });
    });
    this.client.on('reconnect', () => this.logger.warn('Повторное подключение к MQTT...'));
    this.client.on('error', error => this.logger.error(`MQTT: ${error.message}`));
    this.client.on('message', (receivedTopic, payload) => {
      void this.handleMessage(receivedTopic, payload.toString('utf8'));
    });
  }

  onModuleDestroy() {
    this.client?.end(true);
    this.client = undefined;
  }

  private async handleMessage(topic: string, raw: string) {
    const match = /^prometey\/v1\/devices\/([^/]+)\/telemetry$/.exec(topic);
    if (!match || !UUID_PATTERN.test(match[1])) {
      this.logger.warn(`Отклонён неожиданный MQTT-топик: ${topic}`);
      return;
    }

    let body: unknown;
    try {
      body = JSON.parse(raw);
    } catch {
      this.logger.warn(`Некорректный JSON в MQTT-топике ${topic}`);
      return;
    }

    try {
      const result = await this.telemetry.receiveFromMqtt(match[1], body as TelemetryMessageDto);
      this.logger.log(`MQTT принято: ${result.device_code}; message_id=${result.message_id}; сохранено=${result.measurements_saved}`);
    } catch (error) {
      const message = error instanceof Error ? error.message : 'Неизвестная ошибка';
      this.logger.warn(`MQTT-сообщение отклонено (${topic}): ${message}`);
    }
  }
}

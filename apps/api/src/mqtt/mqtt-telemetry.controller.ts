import { Controller, Get, Query } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';

@Controller('api/v1/mqtt-telemetry')
export class MqttTelemetryController {
  constructor(private readonly prisma: PrismaService) {}

  @Get('latest')
  async latest(@Query('limit') limitParam?: string) {
    const parsed = Number.parseInt(limitParam ?? '100', 10);
    const take = Number.isFinite(parsed) ? Math.min(Math.max(parsed, 1), 500) : 100;

    const records = await this.prisma.telemetryRecord.findMany({
      take,
      orderBy: [{ receivedAt: 'desc' }, { id: 'desc' }],
      include: { channel: { include: { device: { select: { code: true, name: true } } } } },
    });

    return records.map((record) => ({
      id: record.id.toString(),
      device_code: record.channel.device.code,
      device_name: record.channel.device.name,
      channel_code: record.channel.code,
      channel_name: record.channel.name,
      value: record.numberValue !== null ? Number(record.numberValue) : record.booleanValue,
      unit: record.channel.unit,
      quality: record.quality,
      recorded_at: record.recordedAt.toISOString(),
      received_at: record.receivedAt.toISOString(),
    }));
  }
}

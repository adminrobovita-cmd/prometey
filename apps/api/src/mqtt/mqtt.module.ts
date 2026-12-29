import { Module } from '@nestjs/common';
import { PrismaModule } from '../prisma/prisma.module';
import { MqttTelemetryController } from './mqtt-telemetry.controller';
import { MqttTelemetryService } from './mqtt-telemetry.service';

@Module({
  imports: [PrismaModule],
  controllers: [MqttTelemetryController],
  providers: [MqttTelemetryService],
})
export class MqttModule {}

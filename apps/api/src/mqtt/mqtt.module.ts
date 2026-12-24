import { Module } from '@nestjs/common';
import { TelemetryModule } from '../telemetry/telemetry.module';
import { MqttService } from './mqtt.service';

@Module({
  imports: [TelemetryModule],
  providers: [MqttService],
})
export class MqttModule {}

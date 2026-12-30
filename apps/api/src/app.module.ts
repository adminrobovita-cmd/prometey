import { Module } from '@nestjs/common';
import { AppController } from './app.controller';
import { AppService } from './app.service';
import { MqttModule } from './mqtt/mqtt.module';
import { PrismaModule } from './prisma/prisma.module';
import { TelemetryModule } from './telemetry/telemetry.module';


@Module({
  imports: [PrismaModule, TelemetryModule, MqttModule],
  controllers: [AppController],
  providers: [AppService],
})
export class AppModule {}

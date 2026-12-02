import { Injectable, ServiceUnavailableException } from '@nestjs/common';
import { PrismaService } from './prisma/prisma.service';

@Injectable()
export class AppService {
  constructor(private readonly prisma: PrismaService) {}

  async getHealth() {
    try {
      await this.prisma.$queryRaw`SELECT 1`;

      return {
        status: 'ok',
        service: 'prometey-api',
        database: {
          status: 'connected',
          type: 'postgresql',
        },
        timestamp: new Date().toISOString(),
      };
    } catch (error) {
      throw new ServiceUnavailableException({
        status: 'error',
        service: 'prometey-api',
        database: {
          status: 'disconnected',
        },
        timestamp: new Date().toISOString(),
      });
    }
  }
}
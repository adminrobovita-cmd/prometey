import mqtt from 'mqtt';

const broker = process.env.MQTT_URL ?? 'mqtt://127.0.0.1:1883';
const deviceCode = process.env.DEVICE_CODE ?? 'BOILER-CTRL-001';
const topic = `prometey/telemetry/${deviceCode}`;
const client = mqtt.connect(broker);

client.on('connect', () => {
  console.log(`Подключён к ${broker}. Публикация в ${topic}. Ctrl+C для остановки.`);
  let counter = 0;
  const publish = () => {
    counter += 1;
    const payload = {
      schema_version: '1.0',
      message_id: `sim-${deviceCode}-${Date.now()}-${counter}`,
      device_code: deviceCode,
      sent_at: new Date().toISOString(),
      measurements: [
        { channel_code: 'SUPPLY_TEMP', value: Number((70 + Math.random() * 5).toFixed(1)), unit: '°C', quality: 'GOOD' },
        { channel_code: 'RETURN_TEMP', value: Number((50 + Math.random() * 5).toFixed(1)), unit: '°C', quality: 'GOOD' },
        { channel_code: 'PRESSURE_ALARM', value: false, unit: null, quality: 'GOOD' },
      ],
    };
    client.publish(topic, JSON.stringify(payload), { qos: 1 }, (error) => {
      if (error) console.error('Ошибка публикации:', error.message);
      else console.log('Отправлено:', payload.message_id);
    });
  };
  publish();
  setInterval(publish, Number(process.env.INTERVAL_MS ?? 5000));
});
client.on('error', (error) => console.error('MQTT:', error.message));

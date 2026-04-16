#include <Wire.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <BLE2902.h>
#include <math.h>

#define MPU_ADDR 0x68
#define SDA_PIN 21
#define SCL_PIN 22
#define MOTOR_PIN 25

#define DEVICE_NAME "HealthVest-ESP32"
#define SERVICE_UUID "12345678-1234-1234-1234-1234567890ab"
#define CHARACTERISTIC_UUID "abcdefab-1234-1234-1234-abcdefabcdef"

namespace Config {
  constexpr float kAlpha = 0.88f;
  constexpr float kGoodPostureMinimum = 80.0f;
  constexpr unsigned long kSampleIntervalMs = 120;
  constexpr unsigned long kVibrationPulseMs = 220;
  constexpr uint16_t kCalibrationSamples = 35;
}

BLEServer* gServer = nullptr;
BLECharacteristic* gCharacteristic = nullptr;
bool gDeviceConnected = false;
bool gOldDeviceConnected = false;

float gBaselinePitch = 0.0f;
float gSmoothedPitch = 0.0f;
bool gCalibrated = false;

unsigned long gLastSampleMs = 0;
unsigned long gMotorUntilMs = 0;
uint32_t gTick = 0;

class VestServerCallbacks : public BLEServerCallbacks {
  void onConnect(BLEServer* pServer) override {
    gDeviceConnected = true;
    Serial.println("BLE client connected");
  }

  void onDisconnect(BLEServer* pServer) override {
    gDeviceConnected = false;
    Serial.println("BLE client disconnected");
    // Do NOT restart advertising here. It is safer to do it in the main loop.
  }
};

void writeRegister(uint8_t reg, uint8_t value) {
  Wire.beginTransmission(MPU_ADDR);
  Wire.write(reg);
  Wire.write(value);
  Wire.endTransmission(true);
}

bool readAccelerometer(int16_t& ax, int16_t& ay, int16_t& az) {
  Wire.beginTransmission(MPU_ADDR);
  Wire.write(0x3B);
  if (Wire.endTransmission(false) != 0) {
    return false;
  }

  const uint8_t requested = Wire.requestFrom(MPU_ADDR, (uint8_t)6, (uint8_t)true);
  if (requested != 6) {
    return false;
  }

  ax = (Wire.read() << 8) | Wire.read();
  ay = (Wire.read() << 8) | Wire.read();
  az = (Wire.read() << 8) | Wire.read();
  return true;
}

float computePitchDegrees(int16_t ax, int16_t ay, int16_t az) {
  const float Ax = ax / 16384.0f;
  const float Ay = ay / 16384.0f;
  const float Az = az / 16384.0f;
  return atan2f(Ax, sqrtf((Ay * Ay) + (Az * Az))) * 180.0f / PI;
}

void setMotor(bool enabled) {
  digitalWrite(MOTOR_PIN, enabled ? HIGH : LOW);
}

void calibrateBaseline() {
  Serial.println("Calibrating posture baseline. Hold upright...");

  float sum = 0.0f;
  uint16_t collected = 0;
  int16_t ax = 0;
  int16_t ay = 0;
  int16_t az = 0;

  while (collected < Config::kCalibrationSamples) {
    if (readAccelerometer(ax, ay, az)) {
      sum += computePitchDegrees(ax, ay, az);
      collected++;
      delay(40);
    } else {
      Serial.println("MPU6050 read failed during calibration, retrying...");
      delay(100);
    }
  }

  gBaselinePitch = sum / Config::kCalibrationSamples;
  gSmoothedPitch = gBaselinePitch;
  gCalibrated = true;

  Serial.print("Baseline pitch: ");
  Serial.println(gBaselinePitch, 2);
}

void setupBle() {
  BLEDevice::init(DEVICE_NAME);

  gServer = BLEDevice::createServer();
  gServer->setCallbacks(new VestServerCallbacks());

  BLEService* service = gServer->createService(SERVICE_UUID);

  gCharacteristic = service->createCharacteristic(
    CHARACTERISTIC_UUID,
    BLECharacteristic::PROPERTY_NOTIFY | BLECharacteristic::PROPERTY_READ
  );

  gCharacteristic->addDescriptor(new BLE2902());
  gCharacteristic->setValue("posture-ready");

  service->start();

  BLEAdvertising* advertising = BLEDevice::getAdvertising();
  advertising->addServiceUUID(SERVICE_UUID);
  advertising->setScanResponse(true);
  advertising->setMinPreferred(0x06); // Helpful for connection reliability 
  advertising->setMinPreferred(0x12);
  advertising->setMinInterval(160);
  advertising->setMaxInterval(320);

  BLEDevice::startAdvertising();

  Serial.println("BLE advertising started");
  Serial.print("Device Name: ");
  Serial.println(DEVICE_NAME);
  Serial.print("Service UUID: ");
  Serial.println(SERVICE_UUID);
  Serial.print("Characteristic UUID: ");
  Serial.println(CHARACTERISTIC_UUID);
}

uint16_t buildFakeEcgSample(uint32_t tick) {
  const float phase = fmodf(tick * 0.45f, 60.0f);
  float y = 0.0f;

  if (phase < 8.0f) {
    y = 0.05f * sinf(phase * 0.7f);
  } else if (phase < 13.0f) {
    y = 0.22f * sinf((phase - 8.0f) * PI / 5.0f);
  } else if (phase < 16.0f) {
    y = -0.20f + ((phase - 13.0f) * 0.05f);
  } else if (phase < 18.0f) {
    y = 1.45f - (phase - 16.0f) * 0.55f;
  } else if (phase < 21.0f) {
    y = -0.70f + (phase - 18.0f) * 0.22f;
  } else if (phase < 30.0f) {
    y = 0.09f * sinf((phase - 21.0f) * PI / 9.0f);
  } else if (phase < 42.0f) {
    y = 0.02f * sinf((phase - 30.0f) * 0.9f);
  } else if (phase < 54.0f) {
    y = 0.32f * sinf((phase - 42.0f) * PI / 12.0f);
  }

  float normalized = (y + 1.0f) / 2.4f;
  if (normalized < 0.0f) normalized = 0.0f;
  if (normalized > 1.0f) normalized = 1.0f;

  return (uint16_t)(normalized * 1023.0f);
}

void sendPacket(float postureAngleDegrees) {
  if (!gDeviceConnected || gCharacteristic == nullptr) {
    return;
  }

  const uint8_t spo2 = 98;
  const uint8_t heartRate = 74;
  const uint8_t stepDelta = 0;
  const uint8_t postureByte = (uint8_t)constrain((int)roundf(postureAngleDegrees), 0, 100);
  const uint16_t ecg = buildFakeEcgSample(gTick);

  uint8_t packet[6];
  packet[0] = spo2;
  packet[1] = heartRate;
  packet[2] = stepDelta;
  packet[3] = postureByte;
  packet[4] = (ecg >> 8) & 0xFF;
  packet[5] = ecg & 0xFF;

  gCharacteristic->setValue(packet, sizeof(packet));
  gCharacteristic->notify();
}

void setup() {
  Serial.begin(115200);
  delay(500);

  Serial.println();
  Serial.println("Starting HealthVest posture firmware...");

  Wire.begin(SDA_PIN, SCL_PIN);
  pinMode(MOTOR_PIN, OUTPUT);
  setMotor(false);

  writeRegister(0x6B, 0x00);
  writeRegister(0x1C, 0x00);

  delay(200);

  calibrateBaseline();
  setupBle();

  Serial.println("POSTURE MONITOR READY");
  Serial.println("Commands: send 'r' in Serial Monitor to recalibrate.");
}

void loop() {
  // Handle BLE disconnection & restart advertising safely
  if (!gDeviceConnected && gOldDeviceConnected) {
    delay(500); // Give the bluetooth stack a moment to get things ready
    gServer->startAdvertising(); // restart advertising
    Serial.println("BLE advertising restarted");
    gOldDeviceConnected = gDeviceConnected;
  }
  // Handle BLE connection
  if (gDeviceConnected && !gOldDeviceConnected) {
    gOldDeviceConnected = gDeviceConnected;
  }

  if (Serial.available()) {
    const char command = (char)Serial.read();
    if (command == 'r' || command == 'R') {
      setMotor(false);
      calibrateBaseline();
    }
  }

  const unsigned long now = millis();

  if (now - gLastSampleMs < Config::kSampleIntervalMs) {
    if (gMotorUntilMs != 0 && now >= gMotorUntilMs) {
      setMotor(false);
      gMotorUntilMs = 0;
    }
    return;
  }

  gLastSampleMs = now;

  int16_t ax = 0;
  int16_t ay = 0;
  int16_t az = 0;

  if (!readAccelerometer(ax, ay, az)) {
    Serial.println("MPU6050 read failed");
    return;
  }

  const float rawPitch = computePitchDegrees(ax, ay, az);

  if (!gCalibrated) {
    gBaselinePitch = rawPitch;
    gSmoothedPitch = rawPitch;
    gCalibrated = true;
  }

  gSmoothedPitch =
      (Config::kAlpha * gSmoothedPitch) + ((1.0f - Config::kAlpha) * rawPitch);

  const float postureDeviation = fabsf(gSmoothedPitch - gBaselinePitch);
  const float postureAngle = constrain(90.0f - postureDeviation, 0.0f, 100.0f);
  const bool badPosture = postureAngle < Config::kGoodPostureMinimum;

  if (badPosture) {
    setMotor(true);
    gMotorUntilMs = now + Config::kVibrationPulseMs;
  }

  sendPacket(postureAngle);
  gTick++;
}
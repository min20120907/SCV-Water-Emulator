import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'firebase_options.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SCV Water Demo',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        primaryColor: Colors.cyanAccent,
        scaffoldBackgroundColor: const Color(0xFF121212),
        colorScheme: const ColorScheme.dark(
          primary: Colors.cyanAccent,
          secondary: Colors.blueAccent,
          surface: const Color(0xFF1E1E1E),
        ),
        sliderTheme: const SliderThemeData(
          showValueIndicator: ShowValueIndicator.onDrag,
        ),
      ),
      home: const WaterSimulatorApp(),
    );
  }
}

// ---------------------------------------------------------------------------
// Digital Twin 狀態與規則引擎 (與 digital_twin/twin_engine.py 規則一致)
// ---------------------------------------------------------------------------
class TwinState {
  String time = '06:00';
  double waterLevel = 45.0;
  double soil = 22.0;
  double temp = 24.0;
  double humidity = 60.0;
  bool rain = false;
  bool leak = false;
  double tds = 120.0;
  double flow = 0.0;
  double cumulative = 0.0;
  bool valveIn = false;
  bool valve1 = false;
  bool valve2 = false;
  String scenario = 'manual';
  String alert = 'NORMAL';
  bool autoRefill = false;
  double kitchenLiters = 0.0; // 廚房当日累計 (每日 40L 額度, DEMO_SCENARIOS §6C)

  void reset() {
    time = '06:00';
    waterLevel = 45.0;
    soil = 22.0;
    temp = 24.0;
    humidity = 60.0;
    rain = false;
    leak = false;
    tds = 120.0;
    flow = 0.0;
    cumulative = 0.0;
    valveIn = false;
    valve1 = false;
    valve2 = false;
    autoRefill = false;
    kitchenLiters = 0.0;
  }
}

class TwinEngine {
  final TwinState s = TwinState();

  static const Map<String, String> scenarios = {
    'manual': '手動模式 (Manual)',
    'good_water': 'S1 正常供水 (Filter & Deliver)',
    'poor_water_divert': 'S2 水質分流 (Poor Water → V2)',
    'filter_flush': 'S3 濾芯自動反洗 (30–60s → V2)',
    'filter_replacement': 'S4 濾芯更換警示 (Flow ↓)',
    'water_saving_reuse': 'S5 中水回收 (Reuse Tank)',
    'morning_garden': '1 清晨花園澆灌 (土乾+無雨 → V2)',
    'hot_afternoon': '2 炎熱午後 (35°C → 順延澆灌)',
    'rainy_morning': '3 雨天清晨 (澆灌抑制)',
    'afternoon_cooking': '4 午後廚房烹飪 (V1, 3 L/min)',
    'evening_shower': '5 傍晚沐浴洗衣 (V1, 8 L/min)',
    'tank_low_refill': '6 水箱低水位補水 (≤5% → IN)',
    'tank_nearly_full': '7 水箱接近滿水位 (≥60% → STOP)',
    'overnight_leak': '8 夜間漏水偵測 (02:30)',
    'damp_cupboard': '9 儲水間濕氣/漏水 (95% RH)',
    'cold_weather': '10 寒潮結冰保護 (<2°C)',
    'excessive_use': '12 異常大量用水 (>10 L/min)',
  };

  void setScenario(String id) {
    s.reset();
    s.scenario = id;
    s.alert = 'NORMAL';
    switch (id) {
      case 'good_water': // S1: acceptable TDS -> IN ON, V1 ON
        s.time = '09:00';
        s.tds = 85;
        s.valveIn = true;
        s.valve1 = true;
        s.flow = 4;
        s.alert = 'FILTER_AND_DELIVER: TDS 85ppm -> 過濾供水 (IN+V1 ON)';
      case 'poor_water_divert': // S2: high TDS -> V1 OFF, V2 ON
        s.time = '10:00';
        s.tds = 385;
        s.flow = 2.5;
        s.valve1 = false;
        s.valve2 = true;
        s.alert = 'POOR_WATER_DIVERT: TDS 385ppm -> 分流至 V2 回收/排水';
      case 'filter_flush': // S3: backwash IN ON, V2 ON 30-60s
        s.time = '14:00';
        s.valveIn = true;
        s.valve2 = true;
        s.flow = 3.5;
        s.alert = 'FILTER_FLUSH: 濾芯反洗中 (30–60s) -> IN+V2 ON';
      case 'filter_replacement': // S4: low flow / pressure drop
        s.flow = 0.2;
        s.alert = 'FAULT: FILTER SERVICE REQUIRED (LOW FLOW/PRESSURE DROP)';
      case 'water_saving_reuse': // S5: reuse mode
        s.valve2 = true;
        s.flow = 2.0;
        s.alert = 'REUSE_MODE: 廢水導向中水回收槽 (V2)';
      case 'morning_garden': // 1: dry soil, no rain, scheduled -> V2
        s.time = '06:00';
        s.temp = 22;
        s.soil = 22;
        s.tds = 110;
        s.flow = 4;
        s.valve2 = true;
        s.alert = 'GARDEN_WATERING: 土壤 22% < 30% 且無雨 -> V2 開 ~5min (20L)';
      case 'hot_afternoon': // 2: 35C, defer peak-sun watering
        s.time = '12:30';
        s.temp = 35;
        s.soil = 18;
        s.tds = 125;
        s.alert = 'HOT_WEATHER_CHECK: 35°C+土乾 -> 順延至傍晚澆灌';
      case 'rainy_morning': // 3: rain suppresses irrigation
        s.time = '07:00';
        s.temp = 19;
        s.soil = 68;
        s.rain = true;
        s.alert = 'RAIN_SUPPRESSION: 降雨中 -> 花園澆灌取消 (V2 保持關閉)';
      case 'afternoon_cooking': // 4: kitchen demand on V1
        s.time = '16:00';
        s.temp = 26;
        s.soil = 40;
        s.tds = 95;
        s.valve1 = true;
        s.flow = 3;
      case 'evening_shower': // 5: evening shower & laundry
        s.time = '19:00';
        s.valve1 = true;
        s.flow = 8;
      case 'tank_low_refill': // 6: <=5% auto refill
        s.time = '15:00';
        s.waterLevel = 4;
        s.autoRefill = true;
        s.valveIn = true;
        s.flow = 5;
      case 'tank_nearly_full': // 7: >=60% stop refill
        s.waterLevel = 65;
        s.autoRefill = true;
        s.valveIn = true;
      case 'overnight_leak': // 8: 02:30 unexpected flow + leak wet
        s.time = '02:30';
        s.temp = 21;
        s.leak = true;
        s.flow = 0.3;
        s.alert = 'LEAK_ALERT: 夜間異常流量 0.3 L/min + 漏水感測 WET -> 關 IN';
      case 'damp_cupboard': // 9: humidity spike + leak tripped
        s.time = '11:00';
        s.humidity = 95;
        s.leak = true;
        s.flow = 0.5;
      case 'cold_weather': // 10: freezing risk
        s.time = '05:00';
        s.temp = -1;
      case 'excessive_use': // 12: abnormal continuous flow
        s.valve1 = true;
        s.flow = 12;
    }
    evaluate();
  }

  void evaluate() {
    // 安全規則優先於排程 (與 twin_engine.py evaluate_rules 一致)
    if (s.leak) {
      s.valveIn = false;
      s.autoRefill = false;
      s.alert = 'CRITICAL: LEAK_DETECTED -> INLET ISOLATED (水源總閘緊急關閉)';
      return;
    }
    if (s.waterLevel <= 5.0) {
      s.autoRefill = true;
      s.valveIn = true;
      s.alert = 'AUTO_FILL: 水箱低水位 (≤5%) -> 自動補水';
    } else if (s.waterLevel >= 60.0 && s.autoRefill) {
      s.autoRefill = false;
      s.valveIn = false;
      s.alert = 'STOP_FILL: 水箱達標 (≥60%) -> 停止補水';
    }
    if (s.tds > 300.0) {
      if (s.valve1) {
        s.valve1 = false;
        s.valve2 = true;
        s.alert = 'POOR_WATER_DIVERT: TDS ${s.tds.toStringAsFixed(0)}ppm > 300 -> 分流 V2';
      }
    }
    if (s.flow > 1.0 && !s.valveIn && !s.valve1 && !s.valve2) {
      s.valveIn = false;
      s.alert = 'WARNING: 異常流量 ${s.flow.toStringAsFixed(1)} L/min (無閥門開啟)';
    }
    if (s.rain && s.valve2 && s.scenario == 'morning_garden') {
      s.valve2 = false;
      s.alert = 'RAIN_SUPPRESSION: 偵測降雨 -> 取消花園澆灌';
    }
    if (s.temp < 2.0 && s.alert == 'NORMAL') {
      s.alert = 'ALERT: FREEZING_RISK (${s.temp.toStringAsFixed(1)}°C) -> 管路結冰保護';
    }
    if (s.flow > 10.0) {
      s.alert = 'ALERT: EXCESSIVE_FLOW (${s.flow.toStringAsFixed(1)} L/min) -> 請檢查異常用水';
    }
    if (s.kitchenLiters > 40.0 && s.alert == 'NORMAL') {
      // 每日額度 40L: 警報但不斷水 (DEMO_SCENARIOS §6C)
      s.alert = 'ALERT: KITCHEN_DAILY_LIMIT (>${s.kitchenLiters.toStringAsFixed(0)}L/40L) -> 提醒節水';
    }
  }

  void step(double dt) {
    if (s.valveIn) {
      s.waterLevel = math.min(100.0, s.waterLevel + (6.0 * dt / 60.0) * 2.0);
    }
    if (s.valve1 || s.valve2) {
      s.waterLevel = math.max(0.0, s.waterLevel - (s.flow * dt / 60.0) * 1.5);
      s.cumulative += s.flow * dt / 60.0;
      if (s.valve1) {
        s.kitchenLiters += s.flow * dt / 60.0;
      }
    }
    if (s.valve2 && s.scenario == 'morning_garden') {
      s.soil = math.min(100.0, s.soil + 0.5 * dt);
    }
    if (!s.rain && !s.valve2) {
      s.soil = math.max(10.0, s.soil - 0.02 * dt);
    }
    // 模擬時鐘: 每 tick 前進 1 分鐘 (跨日重設廚房額度)
    final parts = s.time.split(':');
    var total = int.parse(parts[0]) * 60 + int.parse(parts[1]) + 1;
    total %= 24 * 60;
    if (total == 0) s.kitchenLiters = 0.0;
    s.time =
        '${(total ~/ 60).toString().padLeft(2, '0')}:${(total % 60).toString().padLeft(2, '0')}';
    evaluate();
  }
}

// ---------------------------------------------------------------------------
// UI
// ---------------------------------------------------------------------------
const List<(String, String)> _timeline = [
  ('06:00', '清晨花園檢查：土壤<30% 且無雨 → V2 開 5 分鐘 (~20L)'),
  ('08:00', '早餐廚房用水：用戶指令 → V1 供水並計量'),
  ('12:30', '正午高溫檢查：≥35°C → 改約傍晚澆灌，避免蒸發損失'),
  ('15:00', '水箱水位檢查：≤5% 自動補水，達 60% 停止'),
  ('19:00', '傍晚沐浴洗衣：V1 供水並記錄用量'),
  ('23:00', '夜間守護：異常流量或漏水 → 關 IN 總閘並警報'),
];

class WaterSimulatorApp extends StatefulWidget {
  const WaterSimulatorApp({super.key});

  @override
  State<WaterSimulatorApp> createState() => _WaterSimulatorAppState();
}

class _WaterSimulatorAppState extends State<WaterSimulatorApp> {
  static const _pairingCodePrefKey = 'emu_pairing_code';
  final TwinEngine _engine = TwinEngine();
  final TextEditingController _pairingCodeController = TextEditingController();
  Timer? _tickTimer;
  int _tick = 0;
  String _statusMessage = '準備就緒';
  bool _isSending = false;

  @override
  void initState() {
    super.initState();
    _pairingCodeController.addListener(_onPairingCodeChanged);
    _loadSavedPairingCode();
    // 預設載入 demo 情境: 清晨花園澆灌 (DEMO_SCENARIOS #1)
    _engine.setScenario('morning_garden');
    _startSimulationLoop();
  }

  Future<void> _loadSavedPairingCode() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_pairingCodePrefKey);
    if (!mounted) return;
    setState(() {
      _pairingCodeController.text =
          (saved != null && saved.isNotEmpty) ? saved : 'DEMO_01';
    });
  }

  Future<void> _onPairingCodeChanged() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_pairingCodePrefKey, _pairingCodeController.text.trim());
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    _pairingCodeController.removeListener(_onPairingCodeChanged);
    _pairingCodeController.dispose();
    super.dispose();
  }

  void _startSimulationLoop() {
    _tickTimer?.cancel();
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final s = _engine.s;
      _engine.step(1.0);
      setState(() {
        _isSending = s.flow > 0;
        _statusMessage = _isSending
            ? '上傳中... 總流量 ${s.flow.toStringAsFixed(1)} L/min'
            : '待機中 (無水流)';
      });
      if (_tick++ % 3 == 0 && s.flow > 0) {
        _sendData();
      }
    });
  }

  Future<void> _sendData() async {
    final deviceId = _pairingCodeController.text.trim();
    if (deviceId.isEmpty) return;
    final s = _engine.s;
    // ponytail: 保留舊版 4 鍵欄位讓舊儀表板仍可讀，另附完整 twin 狀態
    final mls = s.flow * 1000 / 60;
    try {
      await FirebaseFirestore.instance
          .collection('readings')
          .doc(deviceId)
          .collection('stream')
          .add({
            'kitchen_flow': s.valve1 ? mls : 0.0,
            'shower_flow': 0.0,
            'bathtub_flow': 0.0,
            'toilet_flow': s.valve2 ? mls : 0.0,
            'twin_time': s.time,
            'twin_water_level': s.waterLevel,
            'twin_soil': s.soil,
            'twin_temp': s.temp,
            'twin_humidity': s.humidity,
            'twin_rain': s.rain,
            'twin_leak': s.leak,
            'twin_tds': s.tds,
            'twin_valve_in': s.valveIn,
            'twin_valve_1': s.valve1,
            'twin_valve_2': s.valve2,
            'twin_scenario': s.scenario,
            'twin_alert': s.alert,
            'twin_kitchen_liters': s.kitchenLiters,
            'timestamp': FieldValue.serverTimestamp(),
          });
    } catch (e) {
      debugPrint('Error: $e');
    }
  }

  Color _alertColor() {
    final a = _engine.s.alert;
    if (a.contains('CRITICAL') || a.contains('LEAK')) return Colors.redAccent;
    if (a.contains('ALERT') || a.contains('FAULT')) return Colors.deepOrangeAccent;
    if (a.startsWith('NORMAL')) return Colors.greenAccent;
    return Colors.cyanAccent;
  }

  BoxDecoration _panel() => BoxDecoration(
        color: Colors.white.withAlpha(13),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white10),
      );

  void _rebuild() => setState(() {});

  Widget _scenarioCard() {
    final s = _engine.s;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _panel(),
      child: Column(
        children: [
          const Row(
            children: [
              Icon(Icons.auto_awesome, color: Colors.cyanAccent),
              SizedBox(width: 8),
              Text('Demo 情境選擇',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 12),
          DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: s.scenario,
              isExpanded: true,
              dropdownColor: const Color(0xFF2A2A2A),
              borderRadius: BorderRadius.circular(8),
              onChanged: (v) {
                if (v == null) return;
                _engine.setScenario(v);
                _rebuild();
              },
              items: TwinEngine.scenarios.entries
                  .map((e) =>
                      DropdownMenuItem(value: e.key, child: Text(e.value)))
                  .toList(),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '模擬時間 ${s.time}　|　${TwinEngine.scenarios[s.scenario] ?? ''}',
            style: TextStyle(color: Colors.grey.shade400, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _alertCard() {
    final s = _engine.s;
    final color = _alertColor();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withAlpha(26),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withAlpha(120)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                s.alert.startsWith('NORMAL')
                    ? Icons.check_circle
                    : Icons.warning_amber_rounded,
                color: color,
              ),
              const SizedBox(width: 8),
              const Text('系統狀態 / 警報',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            s.alert,
            style: TextStyle(color: color, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }

  Widget _valveRow(
    String label,
    IconData icon,
    bool value,
    ValueChanged<bool> onChanged,
  ) {
    return Row(
      children: [
        Icon(icon, color: value ? Colors.cyanAccent : Colors.grey),
        const SizedBox(width: 12),
        Expanded(
          child: Text(label,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
        ),
        Switch(
          value: value,
          onChanged: (v) {
            onChanged(v);
            _engine.evaluate();
            _rebuild();
          },
        ),
      ],
    );
  }

  Widget _valveCard() {
    final s = _engine.s;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _panel(),
      child: Column(
        children: [
          const Row(
            children: [
              Icon(Icons.water_drop, color: Colors.cyanAccent),
              SizedBox(width: 8),
              Text('閥門控制 (1 進 2 出)',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 8),
          _valveRow('水源總閘 Valve IN (補水/緊急斷水)', Icons.water,
              s.valveIn, (v) => s.valveIn = v),
          _valveRow('廚房 / 浴室 Valve 1 (淨水)', Icons.kitchen, s.valve1,
              (v) => s.valve1 = v),
          _valveRow('花園 / 沖廁 / 回收 Valve 2', Icons.park, s.valve2,
              (v) => s.valve2 = v),
          const Divider(),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              Column(
                children: [
                  const Text('即時流量', style: TextStyle(color: Colors.grey)),
                  Text(
                    '${s.flow.toStringAsFixed(1)} L/min',
                    style: const TextStyle(
                        color: Colors.cyanAccent,
                        fontSize: 16,
                        fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              Column(
                children: [
                  const Text('累計用水', style: TextStyle(color: Colors.grey)),
                  Text(
                    '${s.cumulative.toStringAsFixed(1)} L',
                    style: const TextStyle(
                        color: Colors.cyanAccent,
                        fontSize: 16,
                        fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              Column(
                children: [
                  const Text('廚房今日', style: TextStyle(color: Colors.grey)),
                  Text(
                    '${s.kitchenLiters.toStringAsFixed(1)}/40 L',
                    style: TextStyle(
                        color: s.kitchenLiters > 40
                            ? Colors.deepOrangeAccent
                            : Colors.cyanAccent,
                        fontSize: 16,
                        fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              Column(
                children: [
                  const Text('水箱水位', style: TextStyle(color: Colors.grey)),
                  Text(
                    '${s.waterLevel.toStringAsFixed(0)} %',
                    style: TextStyle(
                        color: s.waterLevel <= 5
                            ? Colors.redAccent
                            : Colors.cyanAccent,
                        fontSize: 16,
                        fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sensor(String label, double value, double min, double max,
      String unit, ValueChanged<double> onChanged) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 14)),
            Text(
              '${value.toStringAsFixed(1)} $unit',
              style: const TextStyle(
                  color: Colors.cyanAccent, fontWeight: FontWeight.bold),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _toggle(String label, IconData icon, bool value,
      ValueChanged<bool> onChanged) {
    return Expanded(
      child: Row(
        children: [
          Icon(icon, color: value ? Colors.cyanAccent : Colors.grey),
          const SizedBox(width: 8),
          Expanded(
            child: Text(label,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }

  Widget _sensorCard() {
    final s = _engine.s;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _panel(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.sensors, color: Colors.cyanAccent),
              SizedBox(width: 8),
              Text('虛擬感測器',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 4),
          _sensor('氣溫', s.temp, -5, 45, '°C', (v) => s.temp = v),
          _sensor('土壤濕度', s.soil, 0, 100, '%', (v) => s.soil = v),
          _sensor('水箱水位', s.waterLevel, 0, 100, '%', (v) => s.waterLevel = v),
          _sensor('TDS 水質', s.tds, 0, 500, 'ppm', (v) => s.tds = v),
          _sensor('相對濕度', s.humidity, 0, 100, '%', (v) => s.humidity = v),
          _sensor('水流 (流量感測)', s.flow, 0, 15, 'L/min', (v) => s.flow = v),
          Row(
            children: [
              _toggle('降雨', Icons.opacity, s.rain, (v) => s.rain = v),
              _toggle('漏水', Icons.water_damage, s.leak, (v) => s.leak = v),
            ],
          ),
        ],
      ),
    );
  }

  Widget _timelineCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _panel(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.schedule, color: Colors.cyanAccent),
              SizedBox(width: 8),
              Text('全天運作時間軸',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 12),
          for (final (t, desc) in _timeline)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t,
                    style: const TextStyle(
                        color: Colors.cyanAccent,
                        fontWeight: FontWeight.bold,
                        fontFeatures: [FontFeature.tabularFigures()]),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(desc,
                        style: TextStyle(
                            color: Colors.grey.shade300, fontSize: 13, height: 1.3)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _pairingCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _panel(),
      child: Column(
        children: [
          TextField(
            controller: _pairingCodeController,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 20,
              letterSpacing: 2,
              fontWeight: FontWeight.bold,
            ),
            decoration: const InputDecoration(
              labelText: 'DEVICE ID (配對碼)',
              border: InputBorder.none,
              prefixIcon: Icon(Icons.link, color: Colors.cyanAccent),
            ),
          ),
          Text(
            _statusMessage,
            style: TextStyle(
              color: _isSending ? Colors.cyanAccent : Colors.grey,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('SCV Water 智慧用水模擬器 (Demo)'),
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          if (_isSending)
            const Padding(
              padding: EdgeInsets.only(right: 16),
              child: Icon(Icons.cloud_upload, color: Colors.cyanAccent),
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            _scenarioCard(),
            const SizedBox(height: 16),
            _alertCard(),
            const SizedBox(height: 16),
            _valveCard(),
            const SizedBox(height: 16),
            _sensorCard(),
            const SizedBox(height: 16),
            _timelineCard(),
            const SizedBox(height: 16),
            _pairingCard(),
          ],
        ),
      ),
    );
  }
}

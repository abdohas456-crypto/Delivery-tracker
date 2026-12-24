import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DeliveryTrackerApp());
}

class DeliveryTrackerApp extends StatelessWidget {
  const DeliveryTrackerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'عداد الدليفري',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0D47A1)),
        useMaterial3: true,
      ),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
      home: const TrackerHomePage(),
    );
  }
}

class ShiftRecord {
  final String id;
  final String dateLabel;
  final double distanceKm;
  final double grossIncome;
  final double fuelCost;
  final double oilCost;
  final double netExpenses;
  final double netProfit;
  final List<LatLng> route;

  ShiftRecord({
    required this.id,
    required this.dateLabel,
    required this.distanceKm,
    required this.grossIncome,
    required this.fuelCost,
    required this.oilCost,
    required this.netExpenses,
    required this.netProfit,
    required this.route,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'dateLabel': dateLabel,
        'distanceKm': distanceKm,
        'grossIncome': grossIncome,
        'fuelCost': fuelCost,
        'oilCost': oilCost,
        'netExpenses': netExpenses,
        'netProfit': netProfit,
        'route': route.map((p) => [p.latitude, p.longitude]).toList(),
      };

  factory ShiftRecord.fromJson(Map<String, dynamic> json) {
    final rawRoute = (json['route'] as List<dynamic>? ?? []);
    return ShiftRecord(
      id: json['id'] as String,
      dateLabel: json['dateLabel'] as String,
      distanceKm: (json['distanceKm'] as num).toDouble(),
      grossIncome: (json['grossIncome'] as num).toDouble(),
      fuelCost: (json['fuelCost'] as num).toDouble(),
      oilCost: (json['oilCost'] as num).toDouble(),
      netExpenses: (json['netExpenses'] as num).toDouble(),
      netProfit: (json['netProfit'] as num).toDouble(),
      route: rawRoute
          .map((pair) => LatLng(
                (pair[0] as num).toDouble(),
                (pair[1] as num).toDouble(),
              ))
          .toList(),
    );
  }
}

class TrackerHomePage extends StatefulWidget {
  const TrackerHomePage({super.key});

  @override
  State<TrackerHomePage> createState() => _TrackerHomePageState();
}

class _TrackerHomePageState extends State<TrackerHomePage> {
  final MapController _mapController = MapController();
  bool _isMapReady = false;

  StreamSubscription<Position>? _positionSub;
  bool _isTracking = false;
  Position? _lastAcceptedPos;
  LatLng _currentCenter = const LatLng(30.0444, 31.2357);
  bool _hasLocationFix = false;

  double _distanceMeters = 0.0;
  List<LatLng> _routePoints = [];
  ShiftRecord? _previewShift;

  final TextEditingController _incomeCtrl = TextEditingController();
  final TextEditingController _fuelPriceCtrl = TextEditingController();
  final TextEditingController _kmPerLiterCtrl = TextEditingController();
  final TextEditingController _oilPriceCtrl = TextEditingController();
  final TextEditingController _oilDaysCtrl = TextEditingController();

  List<ShiftRecord> _history = [];

  @override
  void initState() {
    super.initState();
    _loadSavedData();
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _incomeCtrl.dispose();
    _fuelPriceCtrl.dispose();
    _kmPerLiterCtrl.dispose();
    _oilPriceCtrl.dispose();
    _oilDaysCtrl.dispose();
    super.dispose();
  }

  // يدعم الأرقام العربية والإنجليزية والفواصل العشرية
  double _parseNum(String raw) {
    const ar = ['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];
    const en = ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9'];
    String s = raw.trim().replaceAll(',', '.');
    for (int i = 0; i < ar.length; i++) {
      s = s.replaceAll(ar[i], en[i]);
    }
    return double.tryParse(s) ?? 0.0;
  }

  double get _distanceKm => _distanceMeters / 1000.0;
  double get _grossIncome => _parseNum(_incomeCtrl.text);
  double get _fuelPrice => _parseNum(_fuelPriceCtrl.text);
  double get _kmPerLiter => _parseNum(_kmPerLiterCtrl.text);
  double get _oilPrice => _parseNum(_oilPriceCtrl.text);
  double get _oilDays => _parseNum(_oilDaysCtrl.text);

  double get _litersUsed => _kmPerLiter > 0 ? (_distanceKm / _kmPerLiter) : 0.0;
  double get _dailyFuelCost => _litersUsed * _fuelPrice;
  double get _dailyOilCost => _oilDays > 0 ? (_oilPrice / _oilDays) : 0.0;
  double get _netExpenses => _dailyFuelCost + _dailyOilCost;
  double get _netProfit => _grossIncome - _netExpenses;

  Future<void> _loadSavedData() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _fuelPriceCtrl.text = prefs.getString('fuel_price') ?? '';
      _kmPerLiterCtrl.text = prefs.getString('km_per_liter') ?? '';
      _oilPriceCtrl.text = prefs.getString('oil_price') ?? '';
      _oilDaysCtrl.text = prefs.getString('oil_days') ?? '';
      _incomeCtrl.text = prefs.getString('active_income') ?? '';
      _distanceMeters = prefs.getDouble('active_distance_m') ?? 0.0;

      final savedRouteJson = prefs.getString('active_route');
      if (savedRouteJson != null) {
        final decoded = jsonDecode(savedRouteJson) as List<dynamic>;
        _routePoints = decoded
            .map((p) => LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble()))
            .toList();
        if (_routePoints.isNotEmpty) {
          _currentCenter = _routePoints.last;
          _hasLocationFix = true;
        }
      }

      final historyJson = prefs.getStringList('shifts_history') ?? [];
      _history = historyJson
          .map((item) => ShiftRecord.fromJson(jsonDecode(item)))
          .toList();
    });
  }

  Future<void> _saveInputsAndActiveShift() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('fuel_price', _fuelPriceCtrl.text);
    await prefs.setString('km_per_liter', _kmPerLiterCtrl.text);
    await prefs.setString('oil_price', _oilPriceCtrl.text);
    await prefs.setString('oil_days', _oilDaysCtrl.text);
    await prefs.setString('active_income', _incomeCtrl.text);
    await prefs.setDouble('active_distance_m', _distanceMeters);
    await prefs.setString(
      'active_route',
      jsonEncode(_routePoints.map((p) => [p.latitude, p.longitude]).toList()),
    );
  }

  Future<bool> _ensureLocationPermission() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      _showMsg('يرجى تفعيل الـ GPS من إعدادات الهاتف أولاً');
      await Geolocator.openLocationSettings();
      return false;
    }

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      _showMsg('التطبيق يحتاج صلاحية الموقع لتسجيل الكيلومترات');
      return false;
    }
    return true;
  }

  Future<void> _toggleTracking() async {
    if (_isTracking) {
      await _positionSub?.cancel();
      _positionSub = null;
      setState(() => _isTracking = false);
      await _saveInputsAndActiveShift();
      return;
    }

    final ok = await _ensureLocationPermission();
    if (!ok) return;

    setState(() {
      _previewShift = null;
      _isTracking = true;
    });

    LocationSettings locationSettings;
    if (defaultTargetPlatform == TargetPlatform.android) {
      locationSettings = AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 5,
        intervalDuration: const Duration(seconds: 4),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'عداد الدليفري يسجل مسارك',
          notificationText: 'التتبع وحساب الكيلومترات يعمل في الخلفية...',
          enableWakeLock: true,
        ),
      );
    } else {
      locationSettings = const LocationSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 5,
      );
    }

    _positionSub = Geolocator.getPositionStream(
      locationSettings: locationSettings,
    ).listen(_onNewPosition, onError: (e) {
      _showMsg('تعذر قراءة إشارة الـ GPS: $e');
    });
  }

  void _onNewPosition(Position pos) {
    // استبعاد النقاط ذات هامش الخطأ العالي (أكثر من 25 متراً)
    if (pos.accuracy > 25.0) return;

    final newLatLng = LatLng(pos.latitude, pos.longitude);

    if (_lastAcceptedPos == null) {
      _lastAcceptedPos = pos;
      setState(() {
        _currentCenter = newLatLng;
        _hasLocationFix = true;
        if (_routePoints.isEmpty) {
          _routePoints.add(newLatLng);
        }
      });
      if (_isMapReady) {
        _mapController.move(newLatLng, 16.0);
      }
      return;
    }

    final deltaMeters = Geolocator.distanceBetween(
      _lastAcceptedPos!.latitude,
      _lastAcceptedPos!.longitude,
      pos.latitude,
      pos.longitude,
    );

    final elapsedSec =
        pos.timestamp.difference(_lastAcceptedPos!.timestamp).inSeconds;
    // استبعاد القفزات الشاذة للإشارة (سرعة تتجاوز 162 كم/س)
    if (elapsedSec > 0 && (deltaMeters / elapsedSec) > 45.0) {
      return;
    }

    // عدم احتساب التذبذب البسيط أثناء الوقوف (أقل من 6 أمتار)
    if (deltaMeters < 6.0) return;

    _lastAcceptedPos = pos;
    setState(() {
      _distanceMeters += deltaMeters;
      _currentCenter = newLatLng;
      _hasLocationFix = true;
      _routePoints.add(newLatLng);
    });

    if (_isMapReady && _previewShift == null) {
      _mapController.move(newLatLng, _mapController.camera.zoom);
    }
    _saveInputsAndActiveShift();
  }

  Future<void> _finishAndSaveDay() async {
    if (_distanceMeters <= 0 && _grossIncome <= 0) {
      _showMsg('لا توجد مسافة أو دخل مسجل لحفظ اليوم');
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إنهاء وحفظ وردية اليوم؟'),
        content: Text(
          'سيتم حفظ مسافة (${_distanceKm.toStringAsFixed(2)} كم) وصافي ربح (${_netProfit.toStringAsFixed(2)}) في السجل، وتصفير عداد اليوم لوردية جديدة.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('تراجع'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حفظ وتصفير'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    await _positionSub?.cancel();
    _positionSub = null;

    final now = DateTime.now();
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} | ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final record = ShiftRecord(
      id: now.millisecondsSinceEpoch.toString(),
      dateLabel: dateStr,
      distanceKm: _distanceKm,
      grossIncome: _grossIncome,
      fuelCost: _dailyFuelCost,
      oilCost: _dailyOilCost,
      netExpenses: _netExpenses,
      netProfit: _netProfit,
      route: List<LatLng>.from(_routePoints),
    );

    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _isTracking = false;
      _history.insert(0, record);
      _distanceMeters = 0.0;
      _routePoints.clear();
      _lastAcceptedPos = null;
      _incomeCtrl.clear();
      _previewShift = null;
    });

    await prefs.setStringList(
      'shifts_history',
      _history.map((r) => jsonEncode(r.toJson())).toList(),
    );
    await _saveInputsAndActiveShift();
    _showMsg('تم حفظ يوميتك في السجل بنجاح');
  }

  Future<void> _showManualDistanceDialog() async {
    final ctrl = TextEditingController(text: _distanceKm.toStringAsFixed(2));
    final newKm = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تعديل كيلومترات اليوم يدوياً'),
        content: TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'المسافة بالكيلومتر',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, _parseNum(ctrl.text)),
            child: const Text('تحديث'),
          ),
        ],
      ),
    );

    if (newKm != null && newKm >= 0) {
      setState(() => _distanceMeters = newKm * 1000.0);
      _saveInputsAndActiveShift();
    }
  }

  void _openHistorySheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        maxChildSize: 0.9,
        builder: (_, scrollCtrl) => Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'سجل الأيام السابقة',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _history.isEmpty
                    ? const Center(child: Text('لا توجد أيام محفوظة بعد'))
                    : ListView.builder(
                        controller: scrollCtrl,
                        itemCount: _history.length,
                        itemBuilder: (_, i) {
                          final item = _history[i];
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: ListTile(
                              title: Text(
                                '${item.dateLabel} — ${item.distanceKm.toStringAsFixed(2)} كم',
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                              subtitle: Text(
                                'الدخل: ${item.grossIncome.toStringAsFixed(1)} | المصاريف: ${item.netExpenses.toStringAsFixed(1)} (بنزين ${item.fuelCost.toStringAsFixed(1)} + زيت ${item.oilCost.toStringAsFixed(1)})\nصافي الربح: ${item.netProfit.toStringAsFixed(2)}',
                              ),
                              isThreeLine: true,
                              trailing: IconButton(
                                tooltip: 'عرض المسار على الخريطة',
                                icon: const Icon(Icons.route, color: Colors.blue),
                                onPressed: () {
                                  Navigator.pop(ctx);
                                  setState(() => _previewShift = item);
                                  if (_isMapReady && item.route.isNotEmpty) {
                                    _mapController.move(item.route.last, 14.0);
                                  }
                                },
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showMsg(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final activeRoute = _previewShift != null ? _previewShift!.route : _routePoints;
    final displayedKm =
        _previewShift != null ? _previewShift!.distanceKm : _distanceKm;

    return Scaffold(
      appBar: AppBar(
        title: const Text('عداد وحسابات الدليفري'),
        actions: [
          IconButton(
            tooltip: 'تعديل الكيلومترات يدوياً',
            icon: const Icon(Icons.edit_road),
            onPressed: _showManualDistanceDialog,
          ),
          IconButton(
            tooltip: 'سجل الأيام',
            icon: const Icon(Icons.history),
            onPressed: _openHistorySheet,
          ),
        ],
      ),
      body: Column(
        children: [
          // 1. قسم الخريطة ومسار الحركة
          SizedBox(
            height: MediaQuery.of(context).size.height * 0.34,
            child: Stack(
              children: [
                FlutterMap(
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: _currentCenter,
                    initialZoom: 15.0,
                    onMapReady: () => _isMapReady = true,
                  ),
                  children: [
                    TileLayer(
                      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'com.delivery.personal_tracker',
                    ),
                    if (activeRoute.length >= 2)
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: activeRoute,
                            strokeWidth: 5.0,
                            color: _previewShift != null
                                ? Colors.purple
                                : const Color(0xFF1565C0),
                          ),
                        ],
                      ),
                    MarkerLayer(
                      markers: [
                        if (activeRoute.isNotEmpty)
                          Marker(
                            point: activeRoute.first,
                            width: 32,
                            height: 32,
                            child: const Icon(
                              Icons.trip_origin,
                              color: Colors.green,
                              size: 26,
                            ),
                          ),
                        if (_hasLocationFix && _previewShift == null)
                          Marker(
                            point: _currentCenter,
                            width: 42,
                            height: 42,
                            child: const Icon(
                              Icons.two_wheeler,
                              color: Colors.redAccent,
                              size: 34,
                            ),
                          ),
                      ],
                    ),
                    const RichAttributionWidget(
                      attributions: [
                        TextSourceAttribution('OpenStreetMap contributors'),
                      ],
                    ),
                  ],
                ),
                // عداد الكيلومترات العائم فوق الخريطة
                Positioned(
                  top: 10,
                  right: 10,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.78),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.circle,
                          size: 12,
                          color: _isTracking ? Colors.greenAccent : Colors.grey,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${displayedKm.toStringAsFixed(2)} كم',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_previewShift != null)
                  Positioned(
                    bottom: 10,
                    right: 10,
                    left: 10,
                    child: Material(
                      color: Colors.purple.shade800,
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                'مسار محفوظ: ${_previewShift!.dateLabel}',
                                style: const TextStyle(color: Colors.white),
                              ),
                            ),
                            TextButton(
                              onPressed: () =>
                                  setState(() => _previewShift = null),
                              child: const Text(
                                'عودة لليوم',
                                style: TextStyle(color: Colors.amberAccent),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // 2. أزرار التحكم بالوردية وحاسبة صافي الدخل
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: _isTracking
                                ? Colors.orange.shade800
                                : Colors.green.shade700,
                            padding: const EdgeInsets.symmetric(vertical: 13),
                          ),
                          onPressed: _toggleTracking,
                          icon: Icon(
                              _isTracking ? Icons.pause : Icons.play_arrow),
                          label: Text(
                            _isTracking ? 'إيقاف مؤقت' : 'بدء / استكمال الوردية',
                            style: const TextStyle(
                                fontSize: 15, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                          ),
                          onPressed: _finishAndSaveDay,
                          icon: const Icon(Icons.save_outlined),
                          label: const Text('إنهاء اليوم'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // ملخص صافي المصاريف وصافي الربح لحظياً
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .primaryContainer
                          .withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: _SummaryBox(
                                title: 'صافي المصاريف',
                                value: _netExpenses.toStringAsFixed(2),
                                subtitle:
                                    'بنزين: ${_dailyFuelCost.toStringAsFixed(1)} | زيت: ${_dailyOilCost.toStringAsFixed(1)}',
                                color: Colors.deepOrange.shade700,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _SummaryBox(
                                title: 'صافي الربح لليوم',
                                value: _netProfit.toStringAsFixed(2),
                                subtitle:
                                    'استهلاك: ${_litersUsed.toStringAsFixed(2)} لتر بنزين',
                                color: _netProfit >= 0
                                    ? Colors.green.shade800
                                    : Colors.red.shade700,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // خانة إجمالي دخل اليوم
                  _buildNumberField(
                    controller: _incomeCtrl,
                    label: 'إجمالي دخل اليوم (التحصيل الكلي)',
                    icon: Icons.payments_outlined,
                  ),
                  const SizedBox(height: 10),

                  // خانات البنزين
                  Row(
                    children: [
                      Expanded(
                        child: _buildNumberField(
                          controller: _fuelPriceCtrl,
                          label: 'سعر لتر البنزين',
                          icon: Icons.local_gas_station,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildNumberField(
                          controller: _kmPerLiterCtrl,
                          label: 'كم كيلومتر لكل لتر؟',
                          icon: Icons.speed,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // خانات الزيت
                  Row(
                    children: [
                      Expanded(
                        child: _buildNumberField(
                          controller: _oilPriceCtrl,
                          label: 'سعر غيار الزيت',
                          icon: Icons.oil_barrel_outlined,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildNumberField(
                          controller: _oilDaysCtrl,
                          label: 'يُستهلك على كم يوم؟',
                          icon: Icons.calendar_today,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNumberField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
  }) {
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      onChanged: (_) {
        setState(() {});
        _saveInputsAndActiveShift();
      },
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, size: 20),
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}

class _SummaryBox extends StatelessWidget {
  final String title;
  final String value;
  final String subtitle;
  final Color color;

  const _SummaryBox({
    required this.title,
    required this.value,
    required this.subtitle,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(fontSize: 13, color: Colors.black54)),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 11, color: Colors.black54),
          ),
        ],
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:shiftsleep/database/database_helper.dart';
import 'package:shiftsleep/providers/sleep_provider.dart';
import 'package:shiftsleep/repositories/sleep_repository.dart';
import 'package:shiftsleep/services/alarm_service.dart';
import 'package:shiftsleep/services/device_state_reset.dart';
import 'package:shiftsleep/services/orphan_sleep_record_service.dart';
import 'package:shiftsleep/services/revenuecat_key.dart';
import 'package:shiftsleep/services/wake_up_service.dart';
import 'screens/home_screen.dart';


void main() {
  // N26：ensureInitialized と runApp が同じ Zone に入るよう、起動処理を丸ごと包む
  runZoned<Future<void>>(
    _startApp,
    zoneSpecification: kDebugMode
        ? null
        : ZoneSpecification(print: (self, parent, zone, line) {}),
  );
}

Future<void> _startApp() async {
  // N26：デバッグ版以外（release・profile）では print と debugPrint を止める（print は main の Zone で止める）
  if (!kDebugMode) {
    debugPrint = (String? message, {int? wrapWidth}) {};
  }

  WidgetsFlutterBinding.ensureInitialized();

  // 5a：デバッグ版は Test Store（test_）、それ以外は Google Play（goog_）のキー
  final revenueCatApiKey = revenueCatApiKeyFor(debug: kDebugMode);
  // N26：キーが空なら configure しない（PremiumService が Purchases.isConfigured を見て無料版として扱う）
  if (revenueCatApiKey.isEmpty) {
    debugPrint('[main] ℹ️ RevenueCat のキーが空のため configure しません');
  } else {
    try {
      await Purchases.configure(
        PurchasesConfiguration(
          revenueCatApiKey,
        ),
      );
      debugPrint('[main] ✅ RevenueCat initialized');
    } catch (e) {
      print('[main] ❌ RevenueCat initialization failed: $e');
    }
  }


  try {
    await AlarmService.initialize();
    print('[main] ✅ AlarmService initialized successfully');
  } catch (e) {
    print('[main] ❌ AlarmService initialization failed: $e');
  }

  // N222 4/4：バックアップから戻った目印があれば、端末ごとの状態を片付けてから先へ進む
  // 目印がなければ何もしない。何が起きても起動は止めない（知らせはホームが出たあとに出す）
  final deviceStateMessages = await runDeviceStateResetIfRestored();

  // N126：force-stop などで消えたアラームを控えから登録し直す（失敗しても起動は止めない）
  await AlarmService.restoreSavedAlarms();

  // ========== Week 14 追加：日本語ロケール初期化 ==========
  try {
    await initializeDateFormatting('ja_JP');
    print('[main] ✅ DateFormatting initialized for ja_JP');
  } catch (e) {
    print('[main] ⚠️ DateFormatting initialization failed: $e');
  }
  // ================================================================
  
  runApp(MyApp(startupMessages: deviceStateMessages));
}

// ========== Week 8 Phase 4 修正: MultiProvider を MyApp の外側に配置 ==========
class MyApp extends StatelessWidget {
  const MyApp({Key? key, this.startupMessages = const []}) : super(key: key);

  /// N222 4/4：起動時の片付けの知らせ（ホームが出たあとに SnackBar で出す。空なら出さない）
  final List<({String text, bool warning})> startupMessages;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        // SleepRepository を登録
        Provider<SleepRepository>(
          create: (_) => SleepRepository(),
        ),
        // SleepProvider を登録（SleepRepository に依存）
        ChangeNotifierProxyProvider<SleepRepository, SleepProvider>(
          create: (context) => SleepProvider(
            context.read<SleepRepository>(),
          ),
          update: (context, sleepRepository, previous) =>
              previous ?? SleepProvider(sleepRepository),
        ),
      ],
      child: MaterialApp(
        title: 'ShiftSleep',
        theme: ThemeData(
          primarySwatch: Colors.blue,
          useMaterial3: true,
        ),
        home: _HomeScreenWrapper(startupMessages: startupMessages),  // ← 元に戻す
        // home: const _HomeScreenWrapper(),  // ← 元の画面（コメントアウト）
        debugShowCheckedModeBanner: false,
      ),
    );
  }
}

// ========== Week 8 Phase 4 追加: ホーム画面ラッパー（ここで初期化を実行） ==========
class _HomeScreenWrapper extends StatefulWidget {
  const _HomeScreenWrapper({Key? key, this.startupMessages = const []}) : super(key: key);

  /// N222 4/4：起動時の片付けの知らせ
  final List<({String text, bool warning})> startupMessages;

  @override
  State<_HomeScreenWrapper> createState() => _HomeScreenWrapperState();
}

class _HomeScreenWrapperState extends State<_HomeScreenWrapper> {
  @override
  void initState() {
    super.initState();
    
    // ========== Week 8 Phase 4 追加: アプリ起動時に睡眠状態を復元 ==========
    _initializeSleep();
  }

  /// 睡眠状態を復元
  Future<void> _initializeSleep() async {
    print('[_HomeScreenWrapperState] 🛏️  睡眠状態の初期化を開始...');
    // N142：SleepButton を押せるようになる前の時刻（以後に作られた記録は片付けない）
    final appStartedAt = DateTime.now();

    // ここで MultiProvider が存在するので、SleepProvider にアクセス可能
    await Future.delayed(Duration(milliseconds: 500), () async {
      try {
        final sleepProvider = 
          Provider.of<SleepProvider>(context, listen: false);
        // await の前に取得（通知停止で起床した場合の SnackBar 用）
        final messenger = ScaffoldMessenger.of(context);
        // N222 4/4：片付けの知らせ（📦・⚠️）を最初に出す（ほかの知らせはこのあとに続く）
        showDeviceStateResetMessages(messenger, widget.startupMessages);
        await sleepProvider.initializeSleepState();
        print('[_HomeScreenWrapperState] ✅ 睡眠状態の初期化完了');

        // ========== 通知の「停止」ボタンで保存された停止時刻で起床処理 ==========
        final result = await WakeUpService.processPendingAlarmStop(sleepProvider);
        // N142：記録なしの起床では「記録しました」を出さない
        if (result.recordedWake) {
          messenger.showSnackBar(
            const SnackBar(
              content: Text('⏰ アラーム停止時刻で起床を記録しました'),
              duration: Duration(seconds: 3),
            ),
          );
        }
        // N19：⏰ のあとに続けて知らせる
        for (final text in result.warningTexts) {
          messenger.showSnackBar(
            SnackBar(
              content: Text(text),
              backgroundColor: Colors.orange,
              duration: const Duration(seconds: 6),
            ),
          );
        }
        // ======================================================================

        // N142：「今から寝る」の途中で記録だけ残ったものを消す（通知の「停止」の起床のあとに判定する）
        final removed = await OrphanSleepRecordService.cleanUp(
          provider: sleepProvider,
          repository: SleepRepository(),
          appStartedAt: appStartedAt,
        );
        if (removed.isNotEmpty) {
          messenger.showSnackBar(
            SnackBar(
              content: Text(orphanRecordsRemovedText(removed)),
              backgroundColor: Colors.orange,
              duration: const Duration(seconds: 6),
            ),
          );
        }
      } catch (e) {
        print('[_HomeScreenWrapperState] ❌ 睡眠状態の初期化エラー: $e');
      }
    });
  }
  // ======================================================================

  @override
  Widget build(BuildContext context) {
    return const HomeScreen();
  }
}
// ====================================================================================
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:extended_text_field/extended_text_field.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart'
    show ScrollCacheExtent, RenderProxyBox, RenderRepaintBoundary;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:fluwx/fluwx.dart';
import 'package:geocoding/geocoding.dart' as geocoding;
import 'package:gal/gal.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:record/record.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:url_launcher/url_launcher.dart';

import 'chat_socket.dart';
import 'src/chat/compose_metrics.dart';
import 'src/chat/typing_presence.dart';
import 'src/chat/usage_reminder.dart';
import 'takeover_inbox.dart';
import 'takeover_unread.dart';
import 'task_waiting.dart';
import 'src/widgets/chat/task_waiting_card.dart';
import 'companion_api.dart';
import 'models.dart';
import 'src/chat/game_activity_logic.dart';
import 'src/chat/music_activity_logic.dart';
import 'src/chat/reply_ui_delay.dart';
import 'src/payment/alipay_service.dart';
import 'src/payment/iap_service.dart';
import 'src/payment/subscription_action.dart';
import 'src/payment/wechat_pay_service.dart';
import 'offline_models.dart';
import 'src/services/client_info.dart';
import 'src/services/device_location.dart';
import 'src/services/startup_location_permission.dart';
import 'src/games/chess_family_engine.dart';
import 'src/games/chinese_checkers_engine.dart';
import 'src/games/gomoku_engine.dart';
import 'src/games/go_engine.dart';
import 'src/games/match3_engine.dart';
import 'src/games/minesweeper_engine.dart';
import 'src/games/native_game_event_outbox.dart';
import 'src/games/game_suspend.dart';
import 'src/games/native_game_record_cache.dart';
import 'src/games/number_merge_engine.dart';
import 'src/games/reversi_engine.dart';
import 'src/games/tetris_duel_engine.dart';
import 'src/widgets/chat/voice_recording_overlay.dart';
import 'src/widgets/agent_avatar_image.dart';
import 'src/voice/voice_call_socket.dart';
import 'src/voice/voice_mic_stream.dart';
import 'src/voice/voice_pcm_player.dart';
import 'src/voice/speaker_playback.dart';
import 'src/widgets/chat/message_entrance.dart';
import 'src/widgets/chat/chat_timeline_timestamp.dart';
import 'src/screens/chat/chat_transcript_controller.dart';
import 'src/services/display_refresh_rate.dart';
import 'src/emoji/emoji_catalog.dart';
import 'src/emoji/emoji_spans.dart';
import 'src/emoji/emoji_text_span_builder.dart';
import 'src/emoji/unified_emoji.dart';
import 'src/utils/agent_status_label.dart';
import 'src/utils/chat_scroll_policy.dart';
import 'src/utils/chat_timestamp_policy.dart';
import 'src/utils/platform_effects.dart';
import 'src/utils/tab_visit_policy.dart';

part 'src/app/auth_gate.dart';
part 'src/app/auth_session_store.dart';
part 'src/auth/wechat_login_service.dart';
part 'src/screens/admin/admin_feedback_page.dart';
part 'src/screens/admin/admin_tools_page.dart';
part 'src/screens/admin/admin_takeover_page.dart';
part 'src/screens/admin/admin_users_page.dart';
part 'src/screens/admin/admin_agent_tts_page.dart';
part 'src/screens/admin/admin_offline_test_page.dart';
part 'src/screens/admin/takeover_activity_sheet.dart';
part 'src/screens/admin/admin_gift_test_page.dart';
part 'src/screens/admin/admin_dashboard_page.dart';
part 'src/screens/admin/admin_chrome.dart';
part 'src/screens/admin/admin_charts.dart';
part 'src/screens/admin/admin_monitoring_page.dart';
part 'src/screens/admin/admin_operations_page.dart';
part 'src/screens/admin/admin_resource_page.dart';
part 'src/screens/admin/admin_chat_settings_page.dart';
part 'src/screens/admin/admin_games_page.dart';
part 'src/screens/admin/admin_form.dart';
part 'src/screens/admin/admin_models_page.dart';
part 'src/screens/admin/admin_payments_page.dart';
part 'src/screens/admin/admin_payment_balance_tabs.dart';
part 'src/screens/admin/admin_payment_vip_tabs.dart';
part 'src/screens/admin/admin_payment_grants.dart';
part 'src/screens/admin/admin_payment_quota_tab.dart';
part 'src/screens/admin/admin_vip_activation_page.dart';
part 'src/screens/admin/admin_last_will_sms_page.dart';
part 'src/screens/admin/admin_vip_subscription_page.dart';
part 'src/screens/auth/agent_create_page.dart';
part 'src/screens/auth/avatar_crop_page.dart';
part 'src/screens/auth/realname_gate_page.dart';
part 'src/screens/achievement_page.dart';
part 'src/screens/chat/chat_music_station_state.dart';
part 'src/screens/chat/chat_page.dart';
part 'src/screens/chat/chat_input_chrome.dart';
part 'src/screens/chat/chat_viewport.dart';
part 'src/screens/chat/chat_music_dock.dart';
part 'src/screens/chat/interaction_streak_page.dart';
part 'src/screens/checkin_page.dart';
part 'src/screens/checkin/checkin_calendar.dart';
part 'src/screens/checkin/checkin_date_utils.dart';
part 'src/screens/checkin/checkin_detail_sheet.dart';
part 'src/screens/checkin/checkin_editor_controls.dart';
part 'src/screens/checkin/checkin_editor_sheet.dart';
part 'src/screens/checkin/checkin_shared_widgets.dart';
part 'src/screens/checkin/checkin_task_list.dart';
part 'src/screens/checkin/checkin_tokens.dart';
part 'src/screens/portal/daily_share_header.dart';
part 'src/screens/capsule_page.dart';
part 'src/screens/capsule/capsule_tokens.dart';
part 'src/screens/capsule/capsule_editor.dart';
part 'src/screens/capsule/capsule_editor_widgets.dart';
part 'src/screens/capsule/capsule_skin_sheet.dart';
part 'src/screens/capsule/capsule_home.dart';
part 'src/screens/capsule/capsule_pending.dart';
part 'src/screens/capsule/capsule_opened_page.dart';
part 'src/screens/capsule/capsule_draft_sheet.dart';
part 'src/screens/capsule/capsule_overlays.dart';
part 'src/screens/capsule/capsule_shared_widgets.dart';
part 'src/screens/portal/daily_share_page.dart';
part 'src/screens/portal/daily_share_preview.dart';
part 'src/screens/portal/daily_share_widgets.dart';
part 'src/screens/games/game_page.dart';
part 'src/screens/games/game_hub_ui.dart';
part 'src/screens/games/game_level_sheet.dart';
part 'src/screens/games/gomoku_game_page.dart';
part 'src/screens/games/gomoku_board.dart';
part 'src/screens/games/gomoku_home.dart';
part 'src/screens/games/gomoku_game_screen.dart';
part 'src/screens/games/gomoku_result.dart';
part 'src/screens/games/game_rules_dialog.dart';
part 'src/screens/games/go_game_page.dart';
part 'src/screens/games/go_game_ui.dart';
part 'src/screens/games/chess_family_game_page.dart';
part 'src/screens/games/chess_game_ui.dart';
part 'src/screens/games/xiangqi_game_ui.dart';
part 'src/screens/games/checkers_game_ui.dart';
part 'src/screens/games/minesweeper_game_ui.dart';
part 'src/screens/games/tetris_game_ui.dart';
part 'src/screens/games/merge_game_ui.dart';
part 'src/screens/games/native_casual_game_pages.dart';
part 'src/screens/games/native_game_experience.dart';
part 'src/screens/games/chinese_checkers_board.dart';
part 'src/screens/games/match3_board.dart';
part 'src/screens/games/native_fullscreen_game_surface.dart';
part 'src/screens/games/native_game_overlays.dart';
part 'src/screens/games/native_game_haptics.dart';
part 'src/screens/games/native_game_runtime.dart';
part 'src/screens/games/minesweeper_game_page.dart';
part 'src/screens/games/number_merge_game_page.dart';
part 'src/screens/games/reversi_game_page.dart';
part 'src/screens/games/reversi_home.dart';
part 'src/screens/games/reversi_game_screen.dart';
part 'src/screens/games/reversi_board.dart';
part 'src/screens/games/reversi_result.dart';
part 'src/screens/games/tetris_duel_game_page.dart';
part 'src/screens/last_will_page.dart';
part 'src/screens/last_will/last_will_tokens.dart';
part 'src/screens/last_will/last_will_contacts.dart';
part 'src/screens/last_will/last_will_editor.dart';
part 'src/screens/auth/login_page.dart';
part 'src/screens/shell/main_shell.dart';
part 'src/screens/profile/profile_page.dart';
part 'src/screens/profile/profile_settings_widgets.dart';
part 'src/screens/profile/profile_subpages.dart';
part 'src/screens/profile/profile_support_pages.dart';
part 'src/screens/profile/profile_extra_widgets.dart';
part 'src/screens/profile/no_agent_page.dart';
part 'src/screens/portal/music_page.dart';
part 'src/screens/portal/music_chrome.dart';
part 'src/screens/portal/music_player_stage.dart';
part 'src/screens/portal/music_player_transport.dart';
part 'src/screens/portal/music_favorites_sheet.dart';
part 'src/screens/portal/movie_page.dart';
part 'src/screens/offline/offline_activity_detail_feedback.dart';
part 'src/screens/offline/offline_activity_detail_sheet.dart';
part 'src/screens/offline/offline_activity_detail_shell.dart';
part 'src/screens/offline/offline_activity_action_buttons.dart';
part 'src/screens/offline/offline_activity_page.dart';
part 'src/screens/offline/offline_checkin_page.dart';
part 'src/screens/offline/offline_dialogs.dart';
part 'src/screens/offline/offline_review_page.dart';
part 'src/screens/offline/offline_memory_note.dart';
part 'src/data/china_regions.dart';
part 'src/screens/offline/offline_gift_address_sheet.dart';
part 'src/screens/offline/offline_gift_page.dart';
part 'src/screens/offline/offline_interaction_page.dart';
part 'src/screens/offline/offline_shared_widgets.dart';
part 'src/screens/portal/online_interaction_page.dart';
part 'src/screens/placeholder_page.dart';
part 'src/screens/store/store_bundle_view.dart';
part 'src/screens/store/store_currency_painters.dart';
part 'src/screens/store/store_data.dart';
part 'src/screens/store/store_exchange_view.dart';
part 'src/screens/store/store_item_painters.dart';
part 'src/screens/store/store_models.dart';
part 'src/screens/store/store_page.dart';
part 'src/screens/store/store_payment_page.dart';
part 'src/screens/store/store_recharge_view.dart';
part 'src/screens/store/store_scene_painters.dart';
part 'src/screens/store/store_subscription_hero.dart';
part 'src/screens/store/store_subscription_plan.dart';
part 'src/screens/store/store_subscription_view.dart';
part 'src/screens/store/store_subscription_history_page.dart';
part 'src/screens/store/store_wallet_ledger_page.dart';
part 'src/screens/store/store_widgets.dart';
part 'src/screens/portal/weather_page.dart';
part 'src/screens/portal/weather_home_widgets.dart';
part 'src/screens/portal/weather_forecast_widgets.dart';
part 'src/screens/portal/weather_service.dart';
part 'src/services/checkin_notification_service.dart';
part 'src/services/app_notification_service.dart';
part 'src/services/music_playback_controller.dart';
part 'src/services/push_notification_service.dart';
part 'src/theme/app_theme.dart';
part 'src/theme/app_colors.dart';
part 'src/dialogs/vip_quota_dialogs.dart';
part 'src/widgets/route_ticker_scope.dart';
part 'src/widgets/fit_or_scroll.dart';
part 'src/widgets/achievement_card.dart';
part 'src/widgets/achievement_feedback.dart';
part 'src/widgets/achievement_header.dart';
part 'src/utils/formatting.dart';
part 'src/widgets/chat/cached_media.dart';
part 'src/widgets/chat/chat_header.dart';
part 'src/widgets/chat/usage_reminder_banner.dart';
part 'src/widgets/chat/chat_sidebar.dart';
part 'src/widgets/chat/composer.dart';
part 'src/widgets/chat/inline_banner.dart';
part 'src/widgets/chat/message_widgets.dart';
part 'src/widgets/chat/message_component_card.dart';
part 'src/widgets/chat/message_text_bubbles.dart';
part 'src/widgets/chat/message_image_bubbles.dart';
part 'src/widgets/chat/message_music_card.dart';
part 'src/widgets/chat/game_activity_timeline.dart';
part 'src/widgets/chat/music_activity_timeline.dart';
part 'src/widgets/chat/red_packet_component_card.dart';
part 'src/widgets/chat/gift_component_card.dart';
part 'src/widgets/chat/offline_activity_component_card.dart';
part 'src/widgets/chat/offline_gift_component_card.dart';
part 'src/widgets/chat/location_component_card.dart';
part 'src/widgets/chat/panels.dart';
part 'src/widgets/chat/chat_search_result_rows.dart';
part 'src/screens/chat/red_packet_sheet.dart';
part 'src/screens/chat/red_packet_send_sheet.dart';
part 'src/screens/chat/gift_sheet.dart';
part 'src/screens/chat/gift_picker_page.dart';
part 'src/screens/chat/location_confirm_page.dart';
part 'src/screens/chat/chat_search_page.dart';
part 'src/services/chat_search_history_store.dart';
part 'src/screens/chat/voice_call_sheet.dart';

final RouteObserver<PageRoute<dynamic>> appRouteObserver =
    RouteObserver<PageRoute<dynamic>>();
final AppThemeController appThemeController = AppThemeController();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await DisplayRefreshRate.initialize();
  tzdata.initializeTimeZones();
  tz.setLocalLocation(tz.getLocation('Asia/Shanghai'));
  await appThemeController.restore();
  await CheckinNotificationService.instance.initialize();
  await StartupLocationPermission.instance.requestOnce();
  await PushNotificationService.instance.initialize();
  AppNotificationService.instance.initialize();
  runApp(const CompanionApp());
}

String get defaultApiBaseUrl {
  const configured = String.fromEnvironment('API_BASE_URL');
  if (configured.isNotEmpty) return configured;
  if (kReleaseMode) return 'https://banshengcomp.com/api';
  if (Platform.isAndroid) return 'http://10.0.2.2:8000';
  return 'http://localhost:8000';
}

class CompanionApp extends StatefulWidget {
  const CompanionApp({super.key});

  @override
  State<CompanionApp> createState() => _CompanionAppState();
}

class _CompanionAppState extends State<CompanionApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    DisplayRefreshRate.handleAppLifecycleState(state);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: appThemeController,
      builder: (context, _) {
        final brightness = appThemeController.resolveBrightness(
          WidgetsBinding.instance.platformDispatcher.platformBrightness,
        );
        AppColors.use(brightness);
        return AppThemeScope(
          controller: appThemeController,
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: AppTheme.systemOverlayStyle(brightness),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              title: '伴生',
              navigatorObservers: [appRouteObserver, gameSuspendBinding],
              localizationsDelegates: const [
                GlobalMaterialLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
              ],
              supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
              theme: AppTheme.materialTheme(Brightness.light),
              darkTheme: AppTheme.materialTheme(Brightness.dark),
              themeMode: appThemeController.mode,
              builder: (context, child) {
                return DisplayRefreshGate(
                  child: GameSuspendHost(
                    controller: gameSuspendController,
                    child: DefaultTextStyle.merge(
                      style: const TextStyle(
                        decoration: TextDecoration.none,
                        decorationColor: Colors.transparent,
                      ),
                      child: child ?? const SizedBox.shrink(),
                    ),
                  ),
                );
              },
              home: const AuthGate(),
            ),
          ),
        );
      },
    );
  }
}

class AppThemeScope extends InheritedNotifier<AppThemeController> {
  const AppThemeScope({
    super.key,
    required AppThemeController controller,
    required super.child,
  }) : super(notifier: controller);

  static AppThemeController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppThemeScope>();
    return scope?.notifier ?? appThemeController;
  }
}

class _AppNavCircleButton extends StatelessWidget {
  const _AppNavCircleButton({required this.icon, required this.onPressed});

  static const double _size = 38;
  static const double _iconSize = 17;

  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final colors = AppColors.of(context);
    final isDark = AppColors.isDark(context);
    final iconColor = isDark ? colors.accentDeep : colors.accent;
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size(_size, _size),
      borderRadius: BorderRadius.circular(_size / 2),
      onPressed: enabled ? onPressed : null,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 160),
        opacity: enabled ? 1 : 0.48,
        child: Container(
          width: _size,
          height: _size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isDark
                ? colors.surfaceMuted.withValues(alpha: 0.74)
                : Colors.white.withValues(alpha: 0.60),
            shape: BoxShape.circle,
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.12)
                  : Colors.white.withValues(alpha: 0.72),
            ),
            boxShadow: [
              BoxShadow(
                color: colors.shadow.withValues(alpha: isDark ? 0.70 : 0.10),
                blurRadius: 24,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Icon(icon, color: iconColor, size: _iconSize),
        ),
      ),
    );
  }
}

class AppTheme {
  const AppTheme._();

  static ThemeData materialTheme(Brightness brightness) {
    final colors = AppColors.paletteFor(brightness);
    final scheme =
        ColorScheme.fromSeed(
          seedColor: colors.accent,
          brightness: brightness,
        ).copyWith(
          primary: colors.accent,
          secondary: colors.accentCyan,
          surface: colors.surface,
          onSurface: colors.text,
          error: colors.danger,
          onError: Colors.white,
        );
    final isDark = brightness == Brightness.dark;
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: colors.page,
      fontFamily: '.SF Pro Text',
      cupertinoOverrideTheme: CupertinoThemeData(
        brightness: brightness,
        primaryColor: colors.accent,
        scaffoldBackgroundColor: colors.page,
        textTheme: CupertinoTextThemeData(primaryColor: colors.text),
      ),
      extensions: [colors],
    );
    return base.copyWith(
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        backgroundColor: colors.page,
        foregroundColor: colors.text,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: systemOverlayStyle(brightness),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colors.surface,
        modalBackgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          color: colors.text,
          fontSize: 18,
          fontWeight: FontWeight.w800,
        ),
        contentTextStyle: TextStyle(color: colors.muted, fontSize: 14),
      ),
      dividerTheme: DividerThemeData(color: colors.hairline),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: colors.accent,
          foregroundColor: Colors.white,
          disabledBackgroundColor: colors.surfaceMuted,
          disabledForegroundColor: colors.muted,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.text,
          side: BorderSide(color: colors.hairline),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: colors.accent),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.input,
        hintStyle: TextStyle(color: colors.muted),
        labelStyle: TextStyle(color: colors.muted),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: colors.hairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: colors.hairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: colors.accent, width: 1.4),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: isDark ? const Color(0xFFEDF5FF) : colors.text,
        contentTextStyle: TextStyle(
          color: isDark ? const Color(0xFF101820) : Colors.white,
          fontWeight: FontWeight.w700,
        ),
      ),
      textTheme: base.textTheme.apply(
        bodyColor: colors.text,
        displayColor: colors.text,
      ),
    );
  }

  static SystemUiOverlayStyle systemOverlayStyle(Brightness brightness) {
    final colors = AppColors.paletteFor(brightness);
    final darkIcons = brightness == Brightness.light;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: colors.page,
      systemNavigationBarDividerColor: colors.hairline,
      statusBarIconBrightness: darkIcons ? Brightness.dark : Brightness.light,
      statusBarBrightness: darkIcons ? Brightness.light : Brightness.dark,
      systemNavigationBarIconBrightness: darkIcons
          ? Brightness.dark
          : Brightness.light,
    );
  }
}

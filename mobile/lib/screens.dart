import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'main.dart';
import 'mjpeg_view.dart';
import 'state.dart';

const _statusText = {
  'idle': 'متوقفة',
  'connecting': 'جارٍ الاتصال',
  'live': 'مباشر',
  'reconnecting': 'إعادة الاتصال',
  'error': 'تعذّر الاتصال',
};

void _toast(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

Future<void> _run(BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } on ApiException catch (error) {
    if (context.mounted) _toast(context, error.message);
  }
}

// ───────────────────────── connect ─────────────────────────

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _field = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await AppScope.of(context).connect(_field.text);
    } on ApiException catch (error) {
      setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null) _field.text = data!.text!.trim();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 40),
            const _Mark(size: 64),
            const SizedBox(height: 24),
            Text('كاشف الجرذان', style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 8),
            const Text(
              'الصق رابط ngrok الخاص باللابتوب لمشاهدة الكاميرات والتحكم بالطرد.',
              style: TextStyle(color: Palette.muted, height: 1.6),
            ),
            const SizedBox(height: 28),
            TextField(
              controller: _field,
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'رابط السيرفر',
                hintText: 'https://xxxx.ngrok-free.dev',
                hintTextDirection: TextDirection.ltr,
                errorText: _error,
                errorMaxLines: 3,
                suffixIcon: IconButton(
                  tooltip: 'لصق',
                  icon: const Icon(Icons.content_paste),
                  onPressed: _paste,
                ),
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _submit,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              child: _busy
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('اتصال'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Mark extends StatelessWidget {
  const _Mark({this.size = 32});
  final double size;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: const Color(0xFF090C09),
          borderRadius: BorderRadius.circular(size * 0.28),
          border: Border.all(color: Palette.line),
        ),
        child: Center(
          child: Container(
            width: size * 0.5,
            height: size * 0.5,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Palette.lime, width: size * 0.05),
            ),
            child: Center(
              child: Container(
                width: size * 0.16,
                height: size * 0.16,
                decoration: const BoxDecoration(shape: BoxShape.circle, color: Palette.ember),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ───────────────────────── home ─────────────────────────

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  String _camera = 'cam1';

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final alert = state.latestAlert;
    final showBanner = alert != null && state.alarming(alert.camera) && alert.camera != _camera;
    return Scaffold(
      appBar: AppBar(
        title: const Text('كاشف الجرذان'),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 16),
            child: _Dot(
              color: state.online ? Palette.lime : Palette.ember,
              label: state.online ? 'متصل' : 'غير متصل',
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (!state.online && state.error != null)
            _Banner(text: state.error!, color: Palette.ember),
          if (state.online && !state.modelReady)
            const _Banner(text: 'جارٍ تحميل نموذج الكشف على اللابتوب...', color: Palette.amber),
          if (showBanner)
            _Banner(
              text: 'تم رصد ${alert.label} في ${alert.cameraName}',
              color: Palette.ember,
              action: 'عرض',
              onAction: () => setState(() {
                _tab = 0;
                _camera = alert.camera;
              }),
            ),
          Expanded(
            child: IndexedStack(
              index: _tab,
              children: [
                LiveTab(
                  camera: _camera,
                  visible: _tab == 0,
                  onCamera: (id) => setState(() => _camera = id),
                ),
                const LogTab(),
                const SettingsTab(),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          const NavigationDestination(icon: Icon(Icons.videocam_outlined), label: 'مباشر'),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: state.events.isNotEmpty,
              label: Text('${state.events.length}'),
              child: const Icon(Icons.history),
            ),
            label: 'السجل',
          ),
          const NavigationDestination(icon: Icon(Icons.tune), label: 'الإعدادات'),
        ],
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 13, color: Palette.muted)),
      ],
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.text, required this.color, this.action, this.onAction});
  final String text;
  final Color color;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Expanded(child: Text(text, style: const TextStyle(height: 1.5))),
          if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
        ],
      ),
    );
  }
}

// ───────────────────────── live ─────────────────────────

class LiveTab extends StatelessWidget {
  const LiveTab({super.key, required this.camera, required this.visible, required this.onCamera});
  final String camera;
  final bool visible;
  final ValueChanged<String> onCamera;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final routeOnTop = ModalRoute.of(context)?.isCurrent ?? true;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        SegmentedButton<String>(
          segments: [
            for (final id in cameraIds)
              ButtonSegment(
                value: id,
                label: Text(cameraNames[id]!),
                icon: state.alarming(id)
                    ? const Icon(Icons.warning_amber, color: Palette.ember)
                    : _statusIcon(state.camera(id)['status'] as String?),
              ),
          ],
          selected: {camera},
          showSelectedIcon: false,
          onSelectionChanged: (value) => onCamera(value.first),
        ),
        const SizedBox(height: 14),
        _CameraCard(id: camera, streaming: visible && routeOnTop && state.resumed),
        const SizedBox(height: 14),
        _RepellerCard(id: camera),
        const SizedBox(height: 14),
        _CameraControls(key: ValueKey(camera), id: camera),
      ],
    );
  }

  Widget _statusIcon(String? status) {
    final color = switch (status) {
      'live' => Palette.lime,
      'connecting' || 'reconnecting' => Palette.amber,
      'error' => Palette.ember,
      _ => Palette.muted,
    };
    return Icon(Icons.circle, size: 10, color: color);
  }
}

class _CameraCard extends StatelessWidget {
  const _CameraCard({required this.id, required this.streaming});
  final String id;
  final bool streaming;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final cam = state.camera(id);
    final status = cam['status'] as String? ?? 'idle';
    final live = status == 'live';
    final active = (cam['active'] as List?) ?? const [];
    final spotted = active.isNotEmpty || state.alarming(id);
    final meta = live
        ? (active.isNotEmpty
            ? 'ظاهر الآن: ${active.map((a) => '${a['label']} ${((a['confidence'] as num) * 100).round()}%').join(' · ')}'
            : 'البث ${cam['fps'] ?? 0} إطار/ث · الكشف ${cam['detectFps'] ?? 0}/ث')
        : (cam['message'] as String?)?.isNotEmpty == true
            ? cam['message'] as String
            : 'الكاميرا متوقفة. شغّلها من الأسفل.';

    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: spotted ? Palette.ember : Palette.line, width: spotted ? 2 : 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            onTap: live
                ? () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => FullscreenCamera(id: id),
                    ))
                : null,
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Colors.black),
                  if (live)
                    MjpegView(
                      api: state.api!,
                      cameraId: id,
                      fps: state.fps,
                      active: streaming,
                    )
                  else
                    Center(
                      child: Text(_statusText[status] ?? status,
                          style: const TextStyle(color: Palette.muted)),
                    ),
                  PositionedDirectional(
                    top: 10,
                    start: 10,
                    child: _Chip(
                      text: _statusText[status] ?? status,
                      color: live ? Palette.ember : Palette.muted,
                    ),
                  ),
                  if (spotted)
                    const PositionedDirectional(
                      top: 10,
                      end: 10,
                      child: _Chip(text: 'تم رصد جرذ', color: Palette.ember),
                    ),
                  if (live)
                    const PositionedDirectional(
                      bottom: 8,
                      end: 8,
                      child: Icon(Icons.fullscreen, color: Colors.white70),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Text(meta, style: const TextStyle(color: Palette.muted, height: 1.5)),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.7)),
      ),
      child: Text(text, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700)),
    );
  }
}

class _RepellerCard extends StatefulWidget {
  const _RepellerCard({required this.id});
  final String id;

  @override
  State<_RepellerCard> createState() => _RepellerCardState();
}

class _RepellerCardState extends State<_RepellerCard> {
  bool _busy = false;

  Future<void> _do(Future<void> Function() action) async {
    setState(() => _busy = true);
    await _run(context, action);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final rep = state.repeller(widget.id);
    final online = rep['online'] == true;
    final active = rep['active'] == true;
    final remaining = rep['remaining'] ?? 0;
    final subtitle = rep.isEmpty
        ? 'بانتظار حالة الجهاز من السيرفر'
        : !online
            ? 'وحدة ESP32 غير متصلة (${rep['ip'] ?? ''})'
            : active
                ? 'يعمل الآن · متبقٍ $remaining ث'
                : 'جاهز';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.graphic_eq, color: active ? Palette.ember : Palette.amber),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text('الطرد بالأمواج فوق الصوتية',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                ),
                _Dot(
                  color: !online ? Palette.muted : (active ? Palette.ember : Palette.lime),
                  label: online ? 'ESP32' : 'غير متصل',
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(subtitle, style: const TextStyle(color: Palette.muted)),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy ? null : () => _do(() => state.repel(widget.id)),
                    style: FilledButton.styleFrom(
                      backgroundColor: Palette.ember,
                      foregroundColor: Colors.white,
                      minimumSize: const Size.fromHeight(48),
                    ),
                    icon: const Icon(Icons.campaign_outlined),
                    label: const Text('تشغيل 10 ثوانٍ'),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton(
                  onPressed: _busy || !active ? null : () => _do(() => state.stopRepel(widget.id)),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(96, 48)),
                  child: const Text('إيقاف'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CameraControls extends StatefulWidget {
  const _CameraControls({super.key, required this.id});
  final String id;

  @override
  State<_CameraControls> createState() => _CameraControlsState();
}

class _CameraControlsState extends State<_CameraControls> {
  late final TextEditingController _ip;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ip = TextEditingController(text: AppScope.of(context).ips[widget.id]);
  }

  @override
  void dispose() {
    _ip.dispose();
    super.dispose();
  }

  Future<void> _do(Future<void> Function() action) async {
    setState(() => _busy = true);
    await _run(context, action);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final status = state.camera(widget.id)['status'] as String? ?? 'idle';
    final running = status != 'idle';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('تشغيل الكاميرا على اللابتوب',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            TextField(
              controller: _ip,
              enabled: !running,
              textDirection: TextDirection.ltr,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'عنوان IP للكاميرا', isDense: true),
            ),
            const SizedBox(height: 12),
            running
                ? OutlinedButton(
                    onPressed: _busy ? null : () => _do(() => state.stopCamera(widget.id)),
                    child: const Text('إيقاف الكاميرا'),
                  )
                : FilledButton(
                    onPressed: _busy ? null : () => _do(() => state.startCamera(widget.id, _ip.text)),
                    child: const Text('تشغيل الكاميرا'),
                  ),
          ],
        ),
      ),
    );
  }
}

class FullscreenCamera extends StatefulWidget {
  const FullscreenCamera({super.key, required this.id});
  final String id;

  @override
  State<FullscreenCamera> createState() => _FullscreenCameraState();
}

class _FullscreenCameraState extends State<FullscreenCamera> {
  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations(
        [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: InteractiveViewer(
              maxScale: 5,
              child: MjpegView(
                api: state.api!,
                cameraId: widget.id,
                fps: state.fps,
                active: state.resumed,
              ),
            ),
          ),
          PositionedDirectional(
            top: 12,
            start: 12,
            child: IconButton.filledTonal(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close),
            ),
          ),
          PositionedDirectional(
            bottom: 16,
            end: 16,
            child: FilledButton.icon(
              onPressed: () => _run(context, () => state.repel(widget.id)),
              style: FilledButton.styleFrom(
                backgroundColor: Palette.ember,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.campaign_outlined),
              label: const Text('طرد'),
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── log ─────────────────────────

class LogTab extends StatelessWidget {
  const LogTab({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.events.isEmpty) {
      return const Center(
        child: Text('لا يوجد أي رصد بعد.', style: TextStyle(color: Palette.muted)),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: state.events.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, i) {
        final event = state.events[i];
        final url = state.api!.url(event.snapshot).toString();
        return Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => _SnapshotViewer(url: url),
            )),
            child: Row(
              children: [
                SizedBox(
                  width: 120,
                  height: 80,
                  child: Image.network(
                    url,
                    headers: Api.headers,
                    fit: BoxFit.cover,
                    cacheWidth: 240,
                    errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${event.label} · ${event.cameraName}',
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      Text(
                        '${_formatTime(event.time)} · ثقة ${(event.confidence * 100).round()}%',
                        style: const TextStyle(color: Palette.muted, fontSize: 13),
                      ),
                      if (event.repelled)
                        const Text('تم تشغيل الطرد',
                            style: TextStyle(color: Palette.amber, fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static String _formatTime(DateTime? time) {
    if (time == null) return '';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${time.year}/${two(time.month)}/${two(time.day)} ${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
  }
}

class _SnapshotViewer extends StatelessWidget {
  const _SnapshotViewer({required this.url});
  final String url;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black),
      body: InteractiveViewer(
        maxScale: 5,
        child: Center(child: Image.network(url, headers: Api.headers)),
      ),
    );
  }
}

// ───────────────────────── settings ─────────────────────────

class SettingsTab extends StatelessWidget {
  const SettingsTab({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final serverPush = state.serverPush;
    final pushText = serverPush['ready'] == true
        ? 'اللابتوب جاهز لإرسال الإشعارات'
        : (serverPush['error'] as String?) ?? 'بانتظار حالة السيرفر';
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('الطرد التلقائي عند الرصد'),
                subtitle: const Text('تشغيل ESP32 الموجود في غرفة الكاميرا لمدة 10 ثوانٍ'),
                value: state.autoRepel,
                onChanged: state.online
                    ? (v) => _run(context, () => state.setAutoRepel(v))
                    : null,
              ),
              const Divider(height: 1),
              ListTile(
                title: const Text('حساسية الكشف'),
                subtitle: Slider(
                  value: (state.confidence * 100).clamp(10, 70).toDouble(),
                  min: 10,
                  max: 70,
                  divisions: 60,
                  label: '${(state.confidence * 100).round()}%',
                  onChanged: state.online ? (v) => state.setConfidence(v / 100) : null,
                ),
                trailing: Text('${(state.confidence * 100).round()}%'),
              ),
              const Divider(height: 1),
              SwitchListTile(
                title: const Text('توفير البيانات'),
                subtitle: const Text('4 إطارات/ث بدل 12، لأن باقة ngrok المجانية محدودة'),
                value: state.dataSaver,
                onChanged: state.setDataSaver,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: Icon(Icons.notifications_outlined,
                    color: state.push.ready ? Palette.lime : Palette.ember),
                title: const Text('الإشعارات على هذا الهاتف'),
                subtitle: Text(state.push.message),
              ),
              const Divider(height: 1),
              ListTile(
                leading: Icon(Icons.cloud_outlined,
                    color: serverPush['ready'] == true ? Palette.lime : Palette.ember),
                title: const Text('Firebase على اللابتوب'),
                subtitle: Text(pushText),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Card(
          child: ListTile(
            leading: const Icon(Icons.link),
            title: const Text('رابط السيرفر'),
            subtitle: Text(state.api?.base.toString() ?? '', textDirection: TextDirection.ltr),
            trailing: TextButton(
              onPressed: state.forgetServer,
              child: const Text('تغيير'),
            ),
          ),
        ),
      ],
    );
  }
}

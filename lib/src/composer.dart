import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'envelope.dart';
import 'escrow.dart';
import 'runtime.dart';

const Color kBg = Color(0xFF0E1116);
const Color kPanel = Color(0xFF161B22);
const Color kLine = Color(0xFF252D38);
const Color kText = Color(0xFFE6EDF3);
const Color kMuted = Color(0xFF8B949E);
const Color kAccent = Color(0xFFFF5C38);

/// A frozen frame of the app, at most [maxImageSide] px on its longest side.
class ScreenCapture {
  ScreenCapture({
    required this.image,
    required this.png,
    required this.logicalSize,
  });

  final ui.Image image;
  final Uint8List png;
  final Size logicalSize;

  void dispose() => image.dispose();
}

const int maxImageSide = 1440;
const int maxPngBytes = 2200 * 1024;

/// Freezes [boundary] with `RepaintBoundary.toImage` and encodes it as PNG,
/// lowering the resolution until the file fits [maxPngBytes].
Future<ScreenCapture?> captureBoundary(
  GlobalKey boundaryKey,
  double devicePixelRatio,
) async {
  final boundary =
      boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
  if (boundary == null || boundary.size.isEmpty) return null;
  final logical = boundary.size;
  var ratio = devicePixelRatio < 1 ? 1.0 : devicePixelRatio;
  final longest = logical.longestSide;
  if (longest * ratio > maxImageSide) ratio = maxImageSide / longest;
  SchedulerBinding.instance.scheduleFrame();
  await SchedulerBinding.instance.endOfFrame;
  while (true) {
    final image = await boundary.toImage(pixelRatio: ratio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      image.dispose();
      return null;
    }
    final png = data.buffer.asUint8List();
    if (png.length <= maxPngBytes || ratio <= 0.4) {
      return ScreenCapture(image: image, png: png, logicalSize: logical);
    }
    image.dispose();
    ratio *= 0.75;
  }
}

/// Points and widths are fractions of the picture on screen (0..1), so an
/// annotation stays where the tester put it even if the reporter is resized by
/// the keyboard between the stroke and the send.
class _Stroke {
  _Stroke(this.color, this.width) : points = <Offset>[];

  final Color color;

  /// Fraction of the picture's width.
  final double width;
  final List<Offset> points;
}

class _Hide {
  _Hide(this.rect);

  Rect rect;
}

enum _Tool { pen, hide }

/// The full-screen reporter: the frozen screenshot, a pen, a hide tool, the
/// kind of report, a note, then the send.
class ReportComposer extends StatefulWidget {
  const ReportComposer({
    super.key,
    required this.capture,
    required this.route,
    required this.runtime,
    required this.onClose,
  });

  final ScreenCapture capture;
  final String? route;
  final ClangerRuntime runtime;
  final VoidCallback onClose;

  @override
  State<ReportComposer> createState() => _ReportComposerState();
}

class _ReportComposerState extends State<ReportComposer> {
  final GlobalKey _imageKey = GlobalKey();
  final List<_Stroke> _strokes = <_Stroke>[];
  final List<_Hide> _hides = <_Hide>[];
  final List<Color> _colors = const [
    kAccent,
    Color(0xFFFFD166),
    Color(0xFF4CC9F0),
    Color(0xFF101418),
  ];
  final TextEditingController _note = TextEditingController();

  _Tool _tool = _Tool.pen;
  int _colorIndex = 0;
  double _width = 4;
  int _kind = 0;
  bool _sending = false;
  bool _copied = false;
  /// True when the server kept a wrapped copy of the key, so the dashboard can
  /// open this report as well as the link.
  bool _escrowed = false;
  String? _error;
  String? _link;
  int? _envelopeBytes;

  static const List<String> _kinds = [
    'Something is broken',
    'Looks wrong',
    'Wrong data',
    'An idea',
  ];

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Size get _pictureSize {
    final box = _imageKey.currentContext?.findRenderObject() as RenderBox?;
    return box?.size ?? Size.zero;
  }

  Offset _unit(Offset local) {
    final size = _pictureSize;
    if (size.isEmpty) return Offset.zero;
    return Offset(
      (local.dx / size.width).clamp(0.0, 1.0),
      (local.dy / size.height).clamp(0.0, 1.0),
    );
  }

  void _onPanStart(DragStartDetails details) {
    final point = _unit(details.localPosition);
    final size = _pictureSize;
    setState(() {
      if (_tool == _Tool.pen) {
        _strokes.add(
          _Stroke(
            _colors[_colorIndex],
            size.isEmpty ? 0.01 : _width / size.width,
          )..points.add(point),
        );
      } else {
        _hides.add(_Hide(Rect.fromPoints(point, point)));
      }
    });
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (_strokes.isEmpty && _hides.isEmpty) return;
    final point = _unit(details.localPosition);
    setState(() {
      if (_tool == _Tool.pen && _strokes.isNotEmpty) {
        _strokes.last.points.add(point);
      } else if (_tool == _Tool.hide && _hides.isNotEmpty) {
        _hides.last = _Hide(Rect.fromPoints(_hides.last.rect.topLeft, point));
      }
    });
  }

  void _undo() {
    if (_strokes.isNotEmpty) {
      setState(() => _strokes.removeLast());
    } else if (_hides.isNotEmpty) {
      setState(() => _hides.removeLast());
    }
  }

  Future<Uint8List> _render() async {
    final image = widget.capture.image;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImage(image, Offset.zero, Paint());
    for (final hide in _hides) {
      canvas.drawRect(
        Rect.fromLTRB(
          hide.rect.left * image.width,
          hide.rect.top * image.height,
          hide.rect.right * image.width,
          hide.rect.bottom * image.height,
        ),
        Paint()..color = const Color(0xFF000000),
      );
    }
    for (final stroke in _strokes) {
      if (stroke.points.isEmpty) continue;
      final paint = Paint()
        ..color = stroke.color
        ..strokeWidth = stroke.width * image.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final path = Path()
        ..moveTo(
          stroke.points.first.dx * image.width,
          stroke.points.first.dy * image.height,
        );
      for (final point in stroke.points.skip(1)) {
        path.lineTo(point.dx * image.width, point.dy * image.height);
      }
      canvas.drawPath(path, paint);
    }
    final picture = recorder.endRecording();
    final out = await picture.toImage(image.width, image.height);
    picture.dispose();
    final data = await out.toByteData(format: ui.ImageByteFormat.png);
    out.dispose();
    if (data == null) throw StateError('could not encode the screenshot');
    return data.buffer.asUint8List();
  }

  Future<void> _send() async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final png = await _render();
      // The app's identity is read from the bundle asynchronously at launch.
      // Await it here so the first report of a session carries it too, instead
      // of going out empty and looking like an app that configured nothing.
      await widget.runtime.appInfoReady;
      final manifest = widget.runtime.manifest(
        kind: _kinds[_kind],
        note: _note.text,
        route: widget.route,
      );
      final sealed = await sealReport(manifest: manifest, png: png);
      // The server keeps a wrapped copy of the key so the dashboard inbox can
      // open the report. It drops the header only if it cannot keep it.
      final escrowKey = await Escrow.sealKey(
        endpoint: widget.runtime.config.endpoint,
        key: sealed.key,
      );
      final id = await Uploader(
        widget.runtime.config,
      ).upload(sealed, escrowKey: escrowKey);
      final link = buildReportLink(
        origin: widget.runtime.config.endpoint,
        id: id,
        key: sealed.key,
      );
      if (!mounted) return;
      setState(() {
        _link = link;
        _envelopeBytes = sealed.envelope.length;
        // Whether the server kept a copy decides what the done screen may
        // claim. With a key it can open this report from the dashboard; without
        // one the link really is the only way in, and saying otherwise would
        // send the tester looking for a report that is not there.
        _escrowed = escrowKey != null;
        _sending = false;
        _strokes.clear();
        _hides.clear();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: kBg,
      child: SafeArea(child: _link != null ? _buildDone() : _buildCompose()),
    );
  }

  /// Slides a row out of the way while the keyboard is up without removing it
  /// from the tree. Deleting children from the Column shifts every sibling
  /// below them, and Flutter matches children by position: the note field would
  /// land on a different index, be torn down and rebuilt with no focus, drop
  /// the keyboard, and come back when the inset returned. That loop is why the
  /// keyboard flashed and vanished.
  Widget _collapsible(bool collapsed, Widget child) {
    return ClipRect(
      child: AnimatedAlign(
        alignment: Alignment.topCenter,
        heightFactor: collapsed ? 0 : 1,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        child: child,
      ),
    );
  }

  Widget _buildCompose() {
    // With the keyboard up the picture would be a sliver: the tools and the
    // kinds slide away until it closes.
    final keyboard = View.of(context).viewInsets.bottom > 0;
    final events = widget.runtime.log.events;
    final taps = events.where((e) => e.type == 'tap').length;
    final calls = events.where((e) => e.type == 'http').length;
    final logs = events.where((e) => e.type == 'console').length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(
            children: [
              const Text(
                'Report a bug',
                style: TextStyle(
                  color: kText,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: _sending ? null : widget.onClose,
                child: const Text('Cancel', style: TextStyle(color: kMuted)),
              ),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ColoredBox(
                color: Colors.black,
                child: Center(
                  child: AspectRatio(
                    aspectRatio:
                        widget.capture.image.width /
                        widget.capture.image.height,
                    child: GestureDetector(
                      onPanStart: _sending ? null : _onPanStart,
                      onPanUpdate: _sending ? null : _onPanUpdate,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          RawImage(
                            key: _imageKey,
                            image: widget.capture.image,
                            fit: BoxFit.fill,
                            filterQuality: FilterQuality.medium,
                          ),
                          CustomPaint(
                            painter: _Paint(_strokes, _hides),
                            size: Size.infinite,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        _collapsible(
          keyboard,
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Row(
              children: [
                _toolButton(
                  '✎',
                  _tool == _Tool.pen,
                  () => setState(() => _tool = _Tool.pen),
                ),
                const SizedBox(width: 8),
                _toolButton(
                  '▨',
                  _tool == _Tool.hide,
                  () => setState(() => _tool = _Tool.hide),
                ),
                const SizedBox(width: 12),
                if (_tool == _Tool.pen) ...[
                  for (var i = 0; i < _colors.length; i++)
                    _swatch(
                      _colors[i],
                      i == _colorIndex,
                      () => setState(() => _colorIndex = i),
                    ),
                  const SizedBox(width: 8),
                  _toolButton(_width < 6 ? '•' : '⬤', false, () {
                    setState(() => _width = _width < 6 ? 9 : 4);
                  }),
                ] else
                  const Expanded(
                    child: Text(
                      'Drag over anything private',
                      style: TextStyle(color: kMuted, fontSize: 12),
                    ),
                  ),
                const Spacer(),
                _toolButton('↶', false, _undo),
              ],
            ),
          ),
        ),
        _collapsible(
          keyboard,
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (var i = 0; i < _kinds.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: GestureDetector(
                      onTap: () => setState(() => _kind = i),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: _kind == i
                              ? kAccent.withValues(alpha: 0.16)
                              : kPanel,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: _kind == i ? kAccent : kLine,
                          ),
                        ),
                        child: Text(
                          _kinds[i],
                          style: TextStyle(
                            color: _kind == i ? kAccent : kMuted,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: kPanel,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: kLine),
            ),
            child: TextField(
              controller: _note,
              enabled: !_sending,
              minLines: 1,
              maxLines: 3,
              maxLength: 500,
              style: const TextStyle(color: kText, fontSize: 14),
              cursorColor: kAccent,
              decoration: const InputDecoration(
                hintText: 'What happened?',
                hintStyle: TextStyle(color: kMuted, fontSize: 14),
                border: InputBorder.none,
                counterText: '',
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 12, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _sending
                      ? 'Encrypting and sending…'
                      : '$taps taps · $calls calls · $logs logs',
                  style: const TextStyle(color: kMuted, fontSize: 11),
                ),
              ),
              FilledButton(
                onPressed: _sending ? null : _send,
                style: FilledButton.styleFrom(
                  backgroundColor: kAccent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 14,
                  ),
                ),
                child: Text(_sending ? 'Sending…' : 'Send'),
              ),
            ],
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              _error!,
              style: const TextStyle(color: Color(0xFFFF8A80), fontSize: 11),
            ),
          ),
      ],
    );
  }

  Widget _buildDone() {
    final kb = _envelopeBytes == null
        ? ''
        : ' · ${(_envelopeBytes! / 1024).round()} KB';
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 12),
          const Text(
            'Report is on its way',
            style: TextStyle(
              color: kText,
              fontSize: 20,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            // Both sentences have to be true. When the server kept a copy the
            // dashboard opens it too, so the old "only this link" line was
            // wrong; when it has no copy that line is the honest one.
            _escrowed
                ? 'Open it from your dashboard, or share this link$kb.'
                : 'Only this link can open it$kb.',
            style: const TextStyle(color: kMuted, fontSize: 13),
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: kPanel,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: kLine),
            ),
            child: SelectableText(
              _link!,
              style: const TextStyle(
                color: kText,
                fontSize: 12,
                fontFamily: 'monospace',
              ),
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: _link!));
              if (!mounted) return;
              setState(() => _copied = true);
            },
            icon: const Icon(Icons.copy, size: 16),
            label: Text(_copied ? 'Copied' : 'Copy link'),
            style: FilledButton.styleFrom(
              backgroundColor: kAccent,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: widget.onClose,
            child: const Text('Done', style: TextStyle(color: kMuted)),
          ),
          const Spacer(),
          const Text(
            'The key travels after the #, so the server never sees it.',
            style: TextStyle(color: kMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _toolButton(String glyph, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? kAccent.withValues(alpha: 0.16) : kPanel,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: active ? kAccent : kLine),
        ),
        child: Text(
          glyph,
          style: TextStyle(
            color: active ? kAccent : kText,
            fontSize: 16,
            height: 1,
          ),
        ),
      ),
    );
  }

  Widget _swatch(Color color, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(right: 6),
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: active ? Colors.white : kLine,
            width: active ? 2 : 1,
          ),
        ),
      ),
    );
  }
}

class _Paint extends CustomPainter {
  _Paint(this.strokes, this.hides);

  final List<_Stroke> strokes;
  final List<_Hide> hides;

  @override
  void paint(Canvas canvas, Size size) {
    for (final hide in hides) {
      canvas.drawRect(
        Rect.fromLTRB(
          hide.rect.left * size.width,
          hide.rect.top * size.height,
          hide.rect.right * size.width,
          hide.rect.bottom * size.height,
        ),
        Paint()..color = Colors.black,
      );
    }
    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;
      final paint = Paint()
        ..color = stroke.color
        ..strokeWidth = stroke.width * size.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final path = Path()
        ..moveTo(
          stroke.points.first.dx * size.width,
          stroke.points.first.dy * size.height,
        );
      for (final point in stroke.points.skip(1)) {
        path.lineTo(point.dx * size.width, point.dy * size.height);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_Paint old) => true;
}

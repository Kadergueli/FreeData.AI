part of 'agronomist_pro_screen.dart';

class _ChadHubMapPainter extends CustomPainter {
  final Map<String, List<double>> hubs;
  final double selectedLat;
  final double selectedLon;
  final double minLat;
  final double maxLat;
  final double minLon;
  final double maxLon;

  const _ChadHubMapPainter({
    required this.hubs,
    required this.selectedLat,
    required this.selectedLon,
    required this.minLat,
    required this.maxLat,
    required this.minLon,
    required this.maxLon,
  });

  Offset _toOffset(double lat, double lon, Size size) {
    final x = ((lon - minLon) / (maxLon - minLon)) * size.width;
    final y = ((maxLat - lat) / (maxLat - minLat)) * size.height;
    return Offset(
        x.clamp(8.0, size.width - 8.0), y.clamp(8.0, size.height - 8.0));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = AppColors.borderStrong
      ..strokeWidth = 0.6;
    for (var i = 1; i < 4; i++) {
      final gx = size.width * i / 4;
      final gy = size.height * i / 4;
      canvas.drawLine(Offset(gx, 0), Offset(gx, size.height), gridPaint);
      canvas.drawLine(Offset(0, gy), Offset(size.width, gy), gridPaint);
    }

    final hubPaint = Paint()..color = AppColors.info;
    hubs.forEach((name, ll) {
      final pt = _toOffset(ll[0], ll[1], size);
      canvas.drawCircle(pt, 4.0, hubPaint);
      final tp = TextPainter(
        text: TextSpan(
          text: name,
          style:
              const TextStyle(fontSize: AppText.caption, color: AppColors.body),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas,
          Offset((pt.dx + 5).clamp(2.0, size.width - tp.width - 2), pt.dy - 5));
    });

    final sel = _toOffset(selectedLat, selectedLon, size);
    canvas.drawCircle(sel, 8.0, Paint()..color = const Color(0x33DC2626));
    canvas.drawCircle(sel, 4.5, Paint()..color = AppColors.danger);
  }

  @override
  bool shouldRepaint(covariant _ChadHubMapPainter oldDelegate) =>
      oldDelegate.selectedLat != selectedLat ||
      oldDelegate.selectedLon != selectedLon;
}

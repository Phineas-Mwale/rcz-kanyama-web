/// Direction-based visibility for the main app navigation while reading.
///
/// A small tolerance prevents tiny jitters or a one-pixel bounce from hiding
/// the navigation. The state is pure so the scroll behaviour can be tested
/// without a device.
class BibleScrollChromeTracker {
  BibleScrollChromeTracker({this.threshold = 56, this.minHideOffset = 96})
    : assert(threshold > 0),
      assert(minHideOffset >= 0);

  final double threshold;
  final double minHideOffset;

  bool _visible = true;
  double _accumulated = 0;
  double _direction = 0;

  bool get visible => _visible;

  /// Feeds a vertical scroll delta (positive means scrolling down through the
  /// content) and returns true when visibility changed.
  bool update(double delta, {double? pixels}) {
    if (delta == 0) return false;
    if (!_visible && pixels != null && pixels <= 0) {
      return _setVisible(true);
    }

    final direction = delta > 0 ? 1.0 : -1.0;
    if (direction != _direction) {
      _direction = direction;
      _accumulated = 0;
    }
    _accumulated += delta;

    if (_visible) {
      if (pixels != null && pixels < minHideOffset) {
        _accumulated = 0;
        return false;
      }
      if (_accumulated >= threshold) {
        _accumulated = 0;
        _direction = 0;
        _visible = false;
        return true;
      }
      return false;
    }

    if (_accumulated <= -threshold) {
      _accumulated = 0;
      _direction = 0;
      _visible = true;
      return true;
    }
    return false;
  }

  /// Forces the navigation back into view, for example when the chapter
  /// changes or the reader is re-entered.
  bool show() => _setVisible(true);

  bool _setVisible(bool value) {
    final changed = _visible != value;
    _visible = value;
    _accumulated = 0;
    _direction = 0;
    return changed;
  }
}

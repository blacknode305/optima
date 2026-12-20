import 'package:material_ui/material_ui.dart';

class OptimaTextScaler extends TextScaler {
  const OptimaTextScaler(this.system, this.factor);

  final TextScaler system;
  final double factor;

  @override
  double scale(double fontSize) => system.scale(fontSize) * factor;

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is OptimaTextScaler &&
      system == other.system &&
      factor == other.factor;

  @override
  int get hashCode => Object.hash(system, factor);
}

class OptimaLayout extends ThemeExtension<OptimaLayout> {
  const OptimaLayout(this.factor);

  final double factor;

  static OptimaLayout of(BuildContext context) =>
      Theme.of(context).extension<OptimaLayout>() ?? const OptimaLayout(1);

  double size(double value) => value * factor;

  double get inputHeight => size(48);

  EdgeInsets inputPadding({double horizontal = 12}) =>
      EdgeInsets.symmetric(horizontal: size(horizontal), vertical: size(12));

  BoxConstraints get inputIconConstraints =>
      BoxConstraints(minWidth: size(40), minHeight: inputHeight);

  double get supplySpacing => size(7);
  double get supplyFilterGap => size(12);
  double get supplyTileHeight => size(46);

  EdgeInsets supplyInsets({double top = 10, double bottom = 28}) =>
      EdgeInsets.fromLTRB(size(14), size(top), size(14), size(bottom));

  @override
  OptimaLayout copyWith({double? factor}) =>
      OptimaLayout(factor ?? this.factor);

  @override
  OptimaLayout lerp(OptimaLayout? other, double t) =>
      other == null ? this : OptimaLayout(factor + (other.factor - factor) * t);
}

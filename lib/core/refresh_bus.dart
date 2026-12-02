import 'package:flutter/foundation.dart';

class RefreshBus {
  RefreshBus._();

  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  static void notify({String scope = 'all'}) {
    changes.value++;
  }
}

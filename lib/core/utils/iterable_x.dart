extension KomoIterableX<E> on Iterable<E> {
  E? get firstOrNull => isEmpty ? null : first;

  E? firstWhereOrNull(bool Function(E) test) {
    for (final E element in this) {
      if (test(element)) return element;
    }
    return null;
  }
}

/// 列表下标安全收敛；空列表返回 0。
int clampIndex(int value, int length) =>
    length <= 0 ? 0 : value.clamp(0, length - 1);

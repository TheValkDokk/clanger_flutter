// The generated counter test does not describe this app. This one asserts the
// screen the example actually shows, so a broken import or a missing button is
// caught before anyone runs it on a device.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:clanger_example/main.dart';

void main() {
  testWidgets('the example shows its hint and its button', (tester) async {
    // Pumped directly rather than through Clanger.run: the SDK owns runApp and
    // installing its global hooks under flutter_test would intercept the test
    // binding's own error handling.
    await tester.pumpWidget(const ExampleApp());

    expect(find.text('Shake the device, or tap the ! button.'), findsOneWidget);
    expect(find.byType(FilledButton), findsOneWidget);
  });
}

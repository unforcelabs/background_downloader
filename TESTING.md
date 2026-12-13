# Testing Instructions

Generate the ignored Mockito fixtures from a clean checkout before the unit suite.

```bash
flutter pub get
dart run build_runner build
flutter analyze --no-pub
flutter test --no-pub
```

For the self-contained Android 14+ binary upload regression, set
`ANDROID_SERIAL` to the intended test device and run the following from
the plugin root. The test binds an ephemeral HTTP server on device loopback
and uses synthetic bytes. It exercises colliding task IDs, independent
cancellation, inclusive and open-ended ranges, invalid and empty input, and
completion-only notifications.

```bash
cd example
flutter test -d "$ANDROID_SERIAL" integration_test/uidt_local_test.dart
```

On Android 14 or newer, exercise priority-zero transfers with running and
completion-only notifications, delayed callbacks, grouped progress, denied
notification permission and cancellation after restart. Use two tasks with IDs
`Aa` and `BB` to test identical string hashes. Each should remain independently
queryable and cancellable. Check one complete binary PUT, one valid range and
one invalid range against a controlled server. Verify that interrupting Wi-Fi
or restarting the process never produces two successful transfers for one job.

To run integration tests for the `background_downloader` package (which are more important than the standard dart unit tests), follow these steps:

1. Start the test server:
   ```bash
   python test_server/test_server.py
   ```
2. Navigate to the `example` directory:
   ```bash
   cd example
   ```
3. Run the integration tests script:
   ```bash
   ./run_tests.sh
   ```

**Important Notes:**
- Some integration tests can be a little flaky. A failure doesn't necessarily mean a code change is required.
- Often, re-running only the specific failing integration test is sufficient to confirm if it worked.
- The integration test suite takes approximately 10 to 15 minutes to complete. Check back periodically (every 3 minutes).

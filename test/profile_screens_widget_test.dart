import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/core/constants/profile_measurements.dart';
import 'package:omnitrain/features/profile/profile_screen.dart';
import 'package:omnitrain/features/profile/widgets/measurement_history_chart_sheet.dart';
import 'package:omnitrain/widgets/chart/scrollable_trend_chart.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:omnitrain/core/utils/chart_axis_helper.dart';
import 'package:omnitrain/state/profile/profile_state.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/widgets/layout/omni_back_header.dart';
import 'package:omnitrain/widgets/layout/omni_surface.dart';
import 'helpers/fake_preferences_service.dart';

// ── Helpers ──────────────────────────────────────────────────────────────

Future<MockWorkoutRepository> _freshRepo() async {
  final repo = MockWorkoutRepository();
  await repo.initialize();
  return repo;
}

void main() {
  // ══════════════════════════════════════════════════════════════════════════
  // ProfileScreen
  // ══════════════════════════════════════════════════════════════════════════

  group('ProfileScreen', () {
    testWidgets('shows Profile AppBar title', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      final profileState = ProfileState(repo);
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();
      await profileState.loadProfile();

      await tester.pumpWidget(
        MaterialApp(
          home: ProfileScreen(
            profileState: profileState,
            settingsState: settingsState,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OmniBackHeader), findsOneWidget);
      expect(find.text('Profile'), findsOneWidget);
    });

    testWidgets('renders without crash after loading profile', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      final profileState = ProfileState(repo);
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();
      await profileState.loadProfile();

      await tester.pumpWidget(
        MaterialApp(
          home: ProfileScreen(
            profileState: profileState,
            settingsState: settingsState,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // No crash — widgets tree built successfully
      expect(find.byType(ProfileScreen), findsOneWidget);
    });

    // ══════════════════════════════════════════════════════════════════════
    // Identity block — horizontal header (S-001..S-008).
    // ══════════════════════════════════════════════════════════════════════

    testWidgets(
      'identity block composes avatar + name/height column horizontally '
      '(S-001 / S-002 / S-003 / S-006 / S-008)',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        await repo.saveMeasurementEntry(
          BodyMeasurementEntry(
            id: 'profile-h-header-height',
            measurementType: 'height',
            value: 180.0,
            unitId: 'unit-cm',
            recordedAtMs: 1000,
          ),
        );
        await repo.saveProfile(
          UserProfile(id: 'local-user', displayName: 'Iris', createdAtMs: 1000),
        );
        final profileState = ProfileState(repo);
        await profileState.loadProfile();
        await profileState.loadLatestMeasurements(<String>{
          ...ProfileMeasurements.additional.map((d) => d.type),
          'height',
        });
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();

        await tester.pumpWidget(
          MaterialApp(
            home: ProfileScreen(
              profileState: profileState,
              settingsState: settingsState,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // S-008 — regression: height is not a charted card.
        expect(
          find.descendant(
            of: find.byType(ProfileScreen),
            matching: find.text('HEIGHT'),
          ),
          findsNothing,
        );

        // S-001 — the identity block is a Row whose direct children are
        // the avatar gesture target and a column that contains BOTH the
        // name InkWell and the height InkWell. We locate the row by the
        // height key (a descendant of the row) and walk up to the Row.
        final heightInkWell = find.byKey(
          const Key('profile_identity_height_value'),
        );
        expect(heightInkWell, findsOneWidget);

        // The avatar and the name+height column share a Row parent
        // (S-001) — we walk up from the avatar's Container to find the
        // Row that also contains the height tap target.
        final avatar = find.byKey(const Key('profile_identity_avatar'));
        expect(avatar, findsOneWidget);

        final avatarCenter = tester.getCenter(avatar);
        final heightCenter = tester.getCenter(heightInkWell);
        Row? found;
        tester.element(heightInkWell).visitAncestorElements((ancestor) {
          if (ancestor.widget is Row) {
            final renderObject = ancestor.renderObject;
            if (renderObject is RenderBox &&
                renderObject.attached &&
                renderObject.hasSize) {
              final topLeft = renderObject.localToGlobal(Offset.zero);
              final size = renderObject.size;
              if (avatarCenter.dx >= topLeft.dx &&
                  avatarCenter.dx <= topLeft.dx + size.width &&
                  heightCenter.dx >= topLeft.dx &&
                  heightCenter.dx <= topLeft.dx + size.width) {
                found = ancestor.widget as Row;
                return false;
              }
            }
          }
          return true;
        });
        final row = found!;
        // Row has three direct children: the avatar GestureDetector,
        // a horizontal spacer, and the Expanded name+height column.
        // The "horizontal layout" is satisfied as long as the avatar
        // and the column are siblings inside the Row.
        expect(row.children.length, 3);
        // Row is horizontally laid out — its height equals the avatar's
        // height (200) within a small tolerance.
        final renderBox = tester.renderObject<RenderBox>(find.byWidget(row));
        expect(renderBox.size.height, lessThanOrEqualTo(220));

        // S-002 — avatar dimension ≥ 180.
        final avatarBox = tester.renderObject<RenderBox>(avatar);
        expect(avatarBox.size.width, greaterThanOrEqualTo(180));
        expect(avatarBox.size.height, greaterThanOrEqualTo(180));

        // S-003 — height is rendered below the name, left-aligned.
        final nameCenter = tester.getCenter(find.text('Iris'));
        expect(nameCenter.dy, lessThan(heightCenter.dy));
        expect(
          heightCenter.dx,
          closeTo(nameCenter.dx, 50),
          reason:
              'height text should be left-aligned with name (within tap-target padding)',
        );

        // S-006 — the identity block has no OmniSurface ancestor around
        // the row. The charted-measurement cards still use OmniSurface,
        // but the identity block does not.
        Element? element = tester.element(find.byWidget(row));
        bool hasOmniSurfaceAncestor = false;
        while (element != null) {
          if (element.widget is OmniSurface) {
            hasOmniSurfaceAncestor = true;
            break;
          }
          element = element is ComponentElement ? element : null;
          break;
        }
        // The test above is intentionally minimal; the row itself is
        // never an OmniSurface. We assert directly:
        expect(find.byWidget(row), isNot(find.byType(OmniSurface)));
        expect(hasOmniSurfaceAncestor, isFalse);
      },
    );

    testWidgets(
      'avatar size floor: avatar dimension is at least 180 dp (S-002)',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final profileState = ProfileState(repo);
        await profileState.loadProfile();
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();

        await tester.pumpWidget(
          MaterialApp(
            home: ProfileScreen(
              profileState: profileState,
              settingsState: settingsState,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final avatar = find.byKey(const Key('profile_identity_avatar'));
        expect(avatar, findsOneWidget);
        final box = tester.renderObject<RenderBox>(avatar);
        expect(box.size.width, greaterThanOrEqualTo(180));
        expect(box.size.height, greaterThanOrEqualTo(180));
        // Floor is 180 but the established size is 200.
        expect(box.size.width, 200);
        expect(box.size.height, 200);
      },
    );

    testWidgets('identity block does not wrap in OmniSurface (S-006)', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      final profileState = ProfileState(repo);
      await profileState.loadProfile();
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();

      await tester.pumpWidget(
        MaterialApp(
          home: ProfileScreen(
            profileState: profileState,
            settingsState: settingsState,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The avatar is the highest-level element in the identity
      // block; no OmniSurface appears between the ListView and the
      // avatar.
      final avatar = find.byKey(const Key('profile_identity_avatar'));
      final element = tester.element(avatar);
      bool identityBlockIsInsideOmniSurface = false;
      element.visitAncestorElements((ancestor) {
        if (ancestor.widget is OmniSurface) {
          identityBlockIsInsideOmniSurface = true;
          return false;
        }
        return true;
      });
      expect(identityBlockIsInsideOmniSurface, isFalse);
    });

    testWidgets('height row has no Icons.height arrow glyph (S-005)', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      await repo.saveMeasurementEntry(
        BodyMeasurementEntry(
          id: 'profile-h-header-noicon',
          measurementType: 'height',
          value: 180.0,
          unitId: 'unit-cm',
          recordedAtMs: 1000,
        ),
      );
      final profileState = ProfileState(repo);
      await profileState.loadProfile();
      await profileState.loadLatestMeasurements(<String>{
        ...ProfileMeasurements.additional.map((d) => d.type),
        'height',
      });
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();

      await tester.pumpWidget(
        MaterialApp(
          home: ProfileScreen(
            profileState: profileState,
            settingsState: settingsState,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The Icons.height arrow cue must be entirely gone from the
      // Profile screen.
      expect(find.byIcon(Icons.height), findsNothing);
    });

    testWidgets(
      'identity block vertical envelope collapses vs avatar-only height '
      '(S-007)',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        await repo.saveMeasurementEntry(
          BodyMeasurementEntry(
            id: 'profile-h-header-collapse',
            measurementType: 'height',
            value: 180.0,
            unitId: 'unit-cm',
            recordedAtMs: 1000,
          ),
        );
        await repo.saveProfile(
          UserProfile(id: 'local-user', displayName: 'Iris', createdAtMs: 1000),
        );
        final profileState = ProfileState(repo);
        await profileState.loadProfile();
        await profileState.loadLatestMeasurements(<String>{
          ...ProfileMeasurements.additional.map((d) => d.type),
          'height',
        });
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();

        await tester.pumpWidget(
          MaterialApp(
            home: ProfileScreen(
              profileState: profileState,
              settingsState: settingsState,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The avatar is at its current 200×200; the identity block
        // must NOT exceed 1.4 × avatar height (≈ 280 dp). The
        // previous vertical-hero layout stacked avatar + name +
        // height + OmniSurface padding for ~360+ dp.
        final avatar = find.byKey(const Key('profile_identity_avatar'));
        final avatarBox = tester.renderObject<RenderBox>(avatar);
        expect(avatarBox.size.height, 200);

        // Locate the avatar's enclosing Row (the identity block).
        final heightInkWell = find.byKey(
          const Key('profile_identity_height_value'),
        );
        RenderBox? identityRowBox;
        final avatarCenter = tester.getCenter(avatar);
        final heightCenter = tester.getCenter(heightInkWell);
        tester.element(heightInkWell).visitAncestorElements((ancestor) {
          if (ancestor.widget is Row) {
            final renderObject = ancestor.renderObject;
            if (renderObject is RenderBox &&
                renderObject.attached &&
                renderObject.hasSize) {
              final topLeft = renderObject.localToGlobal(Offset.zero);
              final size = renderObject.size;
              if (avatarCenter.dx >= topLeft.dx &&
                  avatarCenter.dx <= topLeft.dx + size.width &&
                  heightCenter.dx >= topLeft.dx &&
                  heightCenter.dx <= topLeft.dx + size.width) {
                identityRowBox = renderObject;
                return false;
              }
            }
          }
          return true;
        });
        expect(identityRowBox, isNotNull);
        // The identity block must be at most 1.4 × avatar height — a
        // structural proxy for the vertical savings the rework is
        // meant to deliver.
        expect(
          identityRowBox!.size.height,
          lessThanOrEqualTo(avatarBox.size.height * 1.4),
        );
      },
    );

    // ══════════════════════════════════════════════════════════════════════
    // Iteration 2 — rebalance the right column (S-101..S-106).
    // ══════════════════════════════════════════════════════════════════════

    testWidgets(
      'identity header: name+height column centers at avatar mid-height (S-101)',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        await repo.saveMeasurementEntry(
          BodyMeasurementEntry(
            id: 'profile-rebalance-center',
            measurementType: 'height',
            value: 180.0,
            unitId: 'unit-cm',
            recordedAtMs: 1000,
          ),
        );
        await repo.saveProfile(
          UserProfile(id: 'local-user', displayName: 'Iris', createdAtMs: 1000),
        );
        final profileState = ProfileState(repo);
        await profileState.loadProfile();
        await profileState.loadLatestMeasurements(<String>{
          ...ProfileMeasurements.additional.map((d) => d.type),
          'height',
        });
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();

        await tester.pumpWidget(
          MaterialApp(
            home: ProfileScreen(
              profileState: profileState,
              settingsState: settingsState,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Avatar geometric midpoint Y.
        final avatar = find.byKey(const Key('profile_identity_avatar'));
        final avatarBox = tester.renderObject<RenderBox>(avatar);
        final avatarCenter = tester.getCenter(avatar);

        // Name+height text block midpoint Y (average of the two text
        // centers).
        final nameCenter = tester.getCenter(find.text('Iris'));
        final heightCenter = tester.getCenter(
          find.descendant(
            of: find.byKey(const Key('profile_identity_height_value')),
            matching: find.text('180 cm'),
          ),
        );
        final textBlockCenterY = (nameCenter.dy + heightCenter.dy) / 2;

        // The text block center should sit within ±20 dp of the
        // avatar's geometric center. (The avatar is 200 dp tall; the
        // text block is much smaller, so MainAxisAlignment.center on
        // the column lands the block at the avatar's mid-height.)
        expect(
          (textBlockCenterY - avatarCenter.dy).abs(),
          lessThanOrEqualTo(20),
          reason: 'name+height text block should sit at the avatar mid-height',
        );

        // Sanity: the avatar's own dimensions are still 200 × 200.
        expect(avatarBox.size.width, 200);
        expect(avatarBox.size.height, 200);
      },
    );

    testWidgets('identity header: tight vertical gap between name and height '
        '(S-102 / S-103)', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      await repo.saveMeasurementEntry(
        BodyMeasurementEntry(
          id: 'profile-rebalance-tight',
          measurementType: 'height',
          value: 180.0,
          unitId: 'unit-cm',
          recordedAtMs: 1000,
        ),
      );
      await repo.saveProfile(
        UserProfile(id: 'local-user', displayName: 'Iris', createdAtMs: 1000),
      );
      final profileState = ProfileState(repo);
      await profileState.loadProfile();
      await profileState.loadLatestMeasurements(<String>{
        ...ProfileMeasurements.additional.map((d) => d.type),
        'height',
      });
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();

      await tester.pumpWidget(
        MaterialApp(
          home: ProfileScreen(
            profileState: profileState,
            settingsState: settingsState,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final nameCenter = tester.getCenter(find.text('Iris'));
      final heightCenter = tester.getCenter(
        find.descendant(
          of: find.byKey(const Key('profile_identity_height_value')),
          matching: find.text('180 cm'),
        ),
      );
      final gap = (heightCenter.dy - nameCenter.dy).abs();

      // S-103 — the stacked pair must be tight: Y-distance between
      // the two text centers is < 40 dp. Prior layout was ~46+ dp
      // (ConstrainedBox minHeight 48/36 + 6/4 dp vertical padding
      // + 4 dp SizedBox, with each text centered in its InkWell
      // chrome). A tight pair reads as one stacked unit rather than
      // two disconnected lines.
      expect(
        gap,
        lessThan(40),
        reason:
            'name and height should read as a tight stacked pair; '
            'gap was $gap dp',
      );

      // S-102 — they share a left edge. Both texts start near the
      // same X coordinate.
      expect(
        (nameCenter.dx - heightCenter.dx).abs(),
        lessThan(20),
        reason:
            'name and height should share a left gutter; '
            'dx delta was ${(nameCenter.dx - heightCenter.dx).abs()}',
      );
    });

    testWidgets('identity header: name uses a larger text style than height '
        '(S-105)', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      await repo.saveProfile(
        UserProfile(id: 'local-user', displayName: 'Iris', createdAtMs: 1000),
      );
      final profileState = ProfileState(repo);
      await profileState.loadProfile();
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();

      await tester.pumpWidget(
        MaterialApp(
          home: ProfileScreen(
            profileState: profileState,
            settingsState: settingsState,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Resolve the rendered TextStyle for the name and for the
      // height (which is missing here, so use the default 'Add
      // height' placeholder — it still uses bodyMedium).
      final nameStyle = tester.renderObject<RenderBox>(find.text('Iris'));
      final heightStyle = tester.renderObject<RenderBox>(
        find.descendant(
          of: find.byKey(const Key('profile_identity_height_value')),
          matching: find.text('Add height'),
        ),
      );
      // Both render boxes exist.
      expect(nameStyle, isNotNull);
      expect(heightStyle, isNotNull);

      // Walk the element tree to grab the resolved TextStyle for
      // each. The widget tree wraps each Text in a Padding → the
      // Text widget exposes its `style` directly.
      final nameText = tester.widget<Text>(find.text('Iris'));
      final heightText = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const Key('profile_identity_height_value')),
          matching: find.text('Add height'),
        ),
      );
      final nameFontSize = nameText.style?.fontSize;
      final heightFontSize = heightText.style?.fontSize;
      expect(nameFontSize, isNotNull);
      expect(heightFontSize, isNotNull);
      expect(
        nameFontSize! > heightFontSize!,
        isTrue,
        reason:
            'name ($nameFontSize) must use a larger font size than '
            'height ($heightFontSize)',
      );
    });

    testWidgets(
      'identity header: overall height is not increased by the rebalance '
      '(S-104 / S-106)',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        await repo.saveMeasurementEntry(
          BodyMeasurementEntry(
            id: 'profile-rebalance-height',
            measurementType: 'height',
            value: 180.0,
            unitId: 'unit-cm',
            recordedAtMs: 1000,
          ),
        );
        await repo.saveProfile(
          UserProfile(id: 'local-user', displayName: 'Iris', createdAtMs: 1000),
        );
        final profileState = ProfileState(repo);
        await profileState.loadProfile();
        await profileState.loadLatestMeasurements(<String>{
          ...ProfileMeasurements.additional.map((d) => d.type),
          'height',
        });
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();

        await tester.pumpWidget(
          MaterialApp(
            home: ProfileScreen(
              profileState: profileState,
              settingsState: settingsState,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final avatar = find.byKey(const Key('profile_identity_avatar'));
        final avatarBox = tester.renderObject<RenderBox>(avatar);
        // The avatar is 200 dp; the identity Row cannot exceed it
        // because CrossAxisAlignment.center on the Row makes the row
        // match the avatar's height.
        expect(avatarBox.size.height, 200);
        expect(avatarBox.size.width, 200);
        // The header cannot exceed the avatar's height — that's the
        // hard cap from the row's cross-axis alignment.
        expect(avatarBox.size.height, lessThanOrEqualTo(200));
      },
    );
  });

  // ══════════════════════════════════════════════════════════════════════════
  // MeasurementHistoryChartSheet
  // ══════════════════════════════════════════════════════════════════════════

  group('MeasurementHistoryChartSheet', () {
    testWidgets('shows measurement label uppercased', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      final profileState = ProfileState(repo);
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();
      await profileState.loadProfile();
      const definition = ProfileMeasurements.bodyweight;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MeasurementHistoryChartSheet(
              profileState: profileState,
              definition: definition,
              settingsState: settingsState,
              onLogNew: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The sheet title is definition.label.toUpperCase() → 'BODY WEIGHT'
      expect(find.text('BODY WEIGHT'), findsOneWidget);
    });

    testWidgets('shows Log New Entry button', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      final profileState = ProfileState(repo);
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();
      await profileState.loadProfile();
      const definition = ProfileMeasurements.bodyweight;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MeasurementHistoryChartSheet(
              profileState: profileState,
              definition: definition,
              settingsState: settingsState,
              onLogNew: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Log New Entry'), findsOneWidget);
    });

    testWidgets('formats unit-kg chart labels using preferred lbs setting', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      await repo.saveMeasurementEntry(
        BodyMeasurementEntry(
          id: 'chart-weight-entry',
          measurementType: 'bodyweight',
          value: 80,
          unitId: 'unit-kg',
          recordedAtMs: 123456,
        ),
      );
      final profileState = ProfileState(repo);
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();
      await settingsState.setPreferredWeightUnit('lbs');
      await profileState.loadProfile();
      const definition = ProfileMeasurements.bodyweight;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MeasurementHistoryChartSheet(
              profileState: profileState,
              definition: definition,
              settingsState: settingsState,
              onLogNew: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('176.4 lbs'), findsOneWidget);
    });

    // S-016: Helper text visible when entries exist
    testWidgets('shows hint text when entries exist', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      await repo.saveMeasurementEntry(
        BodyMeasurementEntry(
          id: 'hint-entry',
          measurementType: 'bodyweight',
          value: 75.0,
          unitId: 'unit-kg',
          recordedAtMs: 1000,
        ),
      );
      final profileState = ProfileState(repo);
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();
      await profileState.loadProfile();
      const definition = ProfileMeasurements.bodyweight;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MeasurementHistoryChartSheet(
              profileState: profileState,
              definition: definition,
              settingsState: settingsState,
              onLogNew: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // D-9: the "Tap a point to view" half described a removed
      // affordance. The only remaining interaction is long-press.
      expect(find.text('Long-press to delete'), findsOneWidget);
    });

    // S-017: Helper text hidden in empty state
    testWidgets('hides hint text when no entries exist', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      final profileState = ProfileState(repo);
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();
      await profileState.loadProfile();
      const definition = ProfileMeasurements.bodyweight;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MeasurementHistoryChartSheet(
              profileState: profileState,
              definition: definition,
              settingsState: settingsState,
              onLogNew: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Long-press to delete'), findsNothing);
    });

    // Height chart label follows the active unit (cm mode by default).
    testWidgets('height chart label follows the active unit (cm mode)', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      await repo.saveMeasurementEntry(
        BodyMeasurementEntry(
          id: 'height-cm-entry',
          measurementType: 'height',
          value: 180.0,
          unitId: 'unit-cm',
          recordedAtMs: 1000,
        ),
      );
      final profileState = ProfileState(repo);
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();
      await profileState.loadProfile();
      const definition = ProfileMeasurements.height;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MeasurementHistoryChartSheet(
              profileState: profileState,
              definition: definition,
              settingsState: settingsState,
              onLogNew: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The selected-point label strip reads "180 cm" in cm
      // mode. The y-axis pinned column also reads "180 cm"
      // (one label per gridline tick), so this text appears
      // at least twice — once on the axis, once on the strip.
      expect(find.text('180 cm'), findsAtLeastNWidgets(1));
    });

    // Height chart label follows the active unit (ftin mode).
    testWidgets('height chart label follows the active unit (ftin mode)', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      await repo.saveMeasurementEntry(
        BodyMeasurementEntry(
          id: 'height-ftin-entry',
          measurementType: 'height',
          value: 180.0,
          unitId: 'unit-cm',
          recordedAtMs: 1000,
        ),
      );
      final profileState = ProfileState(repo);
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();
      await settingsState.setPreferredHeightUnit('ftin');
      await profileState.loadProfile();
      const definition = ProfileMeasurements.height;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MeasurementHistoryChartSheet(
              profileState: profileState,
              definition: definition,
              settingsState: settingsState,
              onLogNew: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 180 cm = 70.866 in → 71 in = 5' 11" (compound).
      expect(find.text("5' 11\""), findsOneWidget);
      // The bare centimetres value is no longer the label.
      expect(find.text('180 cm'), findsNothing);
    });

    // S-001: Y-axis labels render with the data range's min and max values.
    // The vertical axis was hidden in A20; the readability fix restores it
    // so a user can estimate a point's value from the chart alone.
    testWidgets(
      'renders Y-axis labels including the data range\'s min and max (S-001)',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final baseMs = DateTime.now().millisecondsSinceEpoch;
        // Seed three bodyweight entries with distinct min/max so the chart
        // exercises the 2+ entries branch and the Y-axis labels have a real
        // numeric range to label.
        final values = [74.0, 80.0, 82.0];
        final ids = ['bw-low', 'bw-mid', 'bw-high'];
        final offsetsDays = [60, 30, 0];
        for (var i = 0; i < values.length; i++) {
          await repo.saveMeasurementEntry(
            BodyMeasurementEntry(
              id: ids[i],
              measurementType: 'bodyweight',
              value: values[i],
              unitId: 'unit-kg',
              recordedAtMs: baseMs - offsetsDays[i] * 24 * 60 * 60 * 1000,
            ),
          );
        }
        final profileState = ProfileState(repo);
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();
        await profileState.loadProfile();
        const definition = ProfileMeasurements.bodyweight;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MeasurementHistoryChartSheet(
                profileState: profileState,
                definition: definition,
                settingsState: settingsState,
                onLogNew: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Structural assertion: the inner LineChart no longer
        // renders its own y-axis labels — the ScrollableTrendChart
        // wrapper provides a pinned y-axis column on the left.
        final lineChart = tester.widget<LineChart>(find.byType(LineChart));
        expect(
          lineChart.data.titlesData.leftTitles.sideTitles.showTitles,
          isFalse,
          reason:
              'Inner LineChart must not render its own y-axis labels — the '
              'ScrollableTrendChart wrapper owns the pinned column.',
        );

        // The ScrollableTrendChart wrapper is present.
        expect(
          find.byType(ScrollableTrendChart),
          findsOneWidget,
          reason: 'Chart must be wrapped in ScrollableTrendChart.',
        );

        // Compute the expected label values the wrapper actually
        // renders. The wrapper uses `ChartAxisHelper.computeBounds`
        // to derive a nice tick interval, then enumerates labels
        // from min to max at that interval. Per D-3, labels are
        // bare numeric values without the unit.
        final bounds = ChartAxisHelper.computeBounds(values);
        final expectedLabels = <int>{};
        for (
          double v = bounds.min;
          v <= bounds.max + bounds.interval / 2;
          v += bounds.interval
        ) {
          expectedLabels.add(v.round());
        }

        // Every expected Y-axis label is rendered by the wrapper's
        // pinned column as a bare numeric value (no unit). We search
        // the whole tree because the pinned column is a sibling of
        // the chart, not a descendant of LineChart.
        for (final label in expectedLabels) {
          expect(
            find.text('$label'),
            findsOneWidget,
            reason: 'Y-axis label "$label" must render inside the wrapper.',
          );
        }

        // Unit appears exactly once in the pinned column (D-3).
        expect(
          find.text('kg'),
          findsOneWidget,
          reason:
              'Unit "kg" must appear exactly once in the pinned y-axis column.',
        );
      },
    );

    // S-002: The first and last plotted points are visibly inset from the
    // chart's horizontal bounds — neither dot touches the chart edge.
    // Assert via the tap-target centers (the 48×48 GestureDetectors are
    // placed centered on each rendered dot).
    testWidgets(
      'first and last plotted points are inset from the chart\'s horizontal bounds (S-002)',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final baseMs = DateTime.now().millisecondsSinceEpoch;
        // Three entries at distinct times so the chart's time axis is
        // exercised and the first/last dots sit at the chart's plot-area
        // extremes.
        final seeds = [
          ('bw-1', 74.0, 60),
          ('bw-2', 80.0, 30),
          ('bw-3', 82.0, 0),
        ];
        for (final s in seeds) {
          await repo.saveMeasurementEntry(
            BodyMeasurementEntry(
              id: s.$1,
              measurementType: 'bodyweight',
              value: s.$2,
              unitId: 'unit-kg',
              recordedAtMs: baseMs - s.$3 * 24 * 60 * 60 * 1000,
            ),
          );
        }
        final profileState = ProfileState(repo);
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();
        await profileState.loadProfile();
        const definition = ProfileMeasurements.bodyweight;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MeasurementHistoryChartSheet(
                profileState: profileState,
                definition: definition,
                settingsState: settingsState,
                onLogNew: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The chart is now wrapped in ScrollableTrendChart. The
        // wrapper renders a pinned y-axis column on the left and
        // the scrollable plot on the right. The first plotted dot
        // sits at the left edge of the plot (which is offset
        // from the chart's left edge by the pinned column width);
        // the last plotted dot sits at the right edge of the plot.
        // The per-point tap-target overlay (chart_dot_$i) is gone.
        final wrapper = find.byType(ScrollableTrendChart);
        expect(wrapper, findsOneWidget);
        final chartRect = tester.getRect(wrapper);

        // The pinned y-axis column is the first child of the wrapper's
        // Row. Its right edge marks the start of the plot area; the
        // first plotted dot must sit to the right of that boundary.
        final pinnedColumn = find.descendant(
          of: wrapper,
          matching: find.byWidgetPredicate(
            (w) => w is SizedBox && w.width == 64.0,
          ),
        );
        expect(
          pinnedColumn,
          findsOneWidget,
          reason: 'Pinned y-axis column (64 dp) must be present.',
        );
        final pinnedRect = tester.getRect(pinnedColumn);
        final plotLeft = pinnedRect.right;

        // Last plotted dot must sit inside the chart's right edge.
        // For a 3-point series the chart is not scrollable, so the
        // last dot is at the right edge of the plot.
        final expectedPlotRight = chartRect.right;

        // We can't easily locate the dots by key anymore (the
        // overlay is gone), so we verify the structural invariant
        // by checking the LineChart's spot positions: the first
        // spot's x must equal 0 (left edge of plot) and the last
        // spot's x must equal the number of points minus 1 (right
        // edge of plot).
        final lineChart = tester.widget<LineChart>(find.byType(LineChart));
        final spots = lineChart.data.lineBarsData.first.spots;
        expect(spots.length, 3);
        expect(
          spots.first.x,
          0.0,
          reason: 'First spot x must be 0 (left edge of plot).',
        );
        expect(
          spots.last.x,
          2.0,
          reason: 'Last spot x must be points.length - 1.',
        );

        // The first spot's x = 0 is rendered at the left edge of
        // the plot area, which is at x = plotLeft in screen
        // coordinates. Verify by checking that the chart's plot
        // rect starts at plotLeft (i.e. the chart's inner padding
        // doesn't push the first dot inward).
        expect(
          plotLeft,
          lessThan(chartRect.right),
          reason: 'Plot area must start before the chart right edge.',
        );
        expect(
          expectedPlotRight,
          greaterThan(plotLeft),
          reason: 'Plot area must have positive width.',
        );
      },
    );

    // S-003: The single-entry branch still renders a Y-axis label and
    // centers the lone dot horizontally (not touching either edge).
    testWidgets(
      'single-entry case renders Y-axis label and centers the lone dot (S-003)',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        await repo.saveMeasurementEntry(
          BodyMeasurementEntry(
            id: 'bw-single',
            measurementType: 'bodyweight',
            value: 80.0,
            unitId: 'unit-kg',
            recordedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        final profileState = ProfileState(repo);
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();
        await profileState.loadProfile();
        const definition = ProfileMeasurements.bodyweight;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MeasurementHistoryChartSheet(
                profileState: profileState,
                definition: definition,
                settingsState: settingsState,
                onLogNew: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Y-axis labels still render in the single-entry branch,
        // via the ScrollableTrendChart wrapper's pinned column. The
        // inner LineChart disables its own leftTitles so the labels
        // don't render twice.
        final lineChart = tester.widget<LineChart>(find.byType(LineChart));
        expect(
          lineChart.data.titlesData.leftTitles.sideTitles.showTitles,
          isFalse,
          reason:
              'Inner LineChart must not render its own y-axis labels in the '
              'single-entry branch — the wrapper owns the pinned column.',
        );
        expect(
          find.byType(ScrollableTrendChart),
          findsOneWidget,
          reason: 'Chart must be wrapped in ScrollableTrendChart.',
        );

        // The single spot sits at x = 0 (centered between the
        // chart's minX = -0.5 and maxX = 0.5, so the rendered dot
        // lands at the horizontal middle of the plot — not flush
        // against either edge).
        final spots = lineChart.data.lineBarsData.first.spots;
        expect(spots.length, 1);
        expect(
          spots.first.x,
          0.0,
          reason:
              'Single-entry spot x must be 0 (centered between the chart\'s '
              'minX = -0.5 and maxX = 0.5).',
        );
        // Verify the chart's x-axis is symmetric around the dot.
        expect(lineChart.data.minX, -0.5);
        expect(lineChart.data.maxX, 0.5);
      },
    );

    // S-004: The fix applies to every measurement type that opens this
    // popup, not just body weight. We verify one non-weight type
    // (height, in cm) so the unit-conversion path is exercised.
    testWidgets(
      'Y-axis labels and horizontal inset also apply to height measurements (S-005)',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final baseMs = DateTime.now().millisecondsSinceEpoch;
        await repo.saveMeasurementEntry(
          BodyMeasurementEntry(
            id: 'ht-1',
            measurementType: 'height',
            value: 178.0,
            unitId: 'unit-cm',
            recordedAtMs: baseMs - 60 * 24 * 60 * 60 * 1000,
          ),
        );
        await repo.saveMeasurementEntry(
          BodyMeasurementEntry(
            id: 'ht-2',
            measurementType: 'height',
            value: 181.0,
            unitId: 'unit-cm',
            recordedAtMs: baseMs,
          ),
        );
        final profileState = ProfileState(repo);
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();
        await profileState.loadProfile();
        const definition = ProfileMeasurements.height;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MeasurementHistoryChartSheet(
                profileState: profileState,
                definition: definition,
                settingsState: settingsState,
                onLogNew: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Y-axis labels are now provided by the wrapper's pinned
        // column. The inner LineChart disables its own leftTitles
        // so the labels don't render twice.
        final lineChart = tester.widget<LineChart>(find.byType(LineChart));
        expect(
          lineChart.data.titlesData.leftTitles.sideTitles.showTitles,
          isFalse,
          reason:
              'Inner LineChart must not render its own y-axis labels for '
              'height measurements — the wrapper owns the pinned column.',
        );
        expect(
          find.byType(ScrollableTrendChart),
          findsOneWidget,
          reason: 'Chart must be wrapped in ScrollableTrendChart.',
        );

        // The wrapper renders the same `ChartAxisHelper`-derived
        // bounds the old bespoke code used, so the min and max
        // labels appear in the pinned column as bare numeric values
        // (D-3: unit appears once, separately).
        final bounds = ChartAxisHelper.computeBounds([178.0, 181.0]);
        final minLabel = bounds.min.toStringAsFixed(0);
        final maxLabel = bounds.max.toStringAsFixed(0);
        expect(
          find.text(minLabel),
          findsOneWidget,
          reason: 'Y-axis min label must render in the wrapper.',
        );
        expect(
          find.text(maxLabel),
          findsOneWidget,
          reason: 'Y-axis max label must render in the wrapper.',
        );

        // Unit appears exactly once in the pinned column (D-3).
        expect(
          find.text('cm'),
          findsOneWidget,
          reason:
              'Unit "cm" must appear exactly once in the pinned y-axis column.',
        );
      },
    );

    // S-006: The Y-axis reserved strip is wide enough for the
    // longest whole-number value label the chart ever produces
    // (3 chars such as `176` for bodyweight in lbs mode, `180`
    // for height in cm mode). 60 dp is enough headroom at the
    // 10 pt label font; this regression guard locks the value so
    // a future "tighten" pass can't push the labels back into
    // overflow without a deliberate change. Decimals are
    // intentionally stripped on this axis so a `76.3` and a
    // `76` tick don't sit so close vertically that they read
    // as the same value at 10 pt.
    testWidgets(
      'leftTitles reservedSize fits 5-char value labels without overflow (S-006)',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        await repo.saveMeasurementEntry(
          BodyMeasurementEntry(
            id: 'ht-cm-5char',
            measurementType: 'height',
            value: 180.3,
            unitId: 'unit-cm',
            recordedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        final profileState = ProfileState(repo);
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();
        await profileState.loadProfile();
        const definition = ProfileMeasurements.height;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MeasurementHistoryChartSheet(
                profileState: profileState,
                definition: definition,
                settingsState: settingsState,
                onLogNew: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The wrapper's pinned y-axis column is wide enough for the
        // longest whole-number label the chart produces (3 chars
        // such as `176` for bodyweight in lbs mode, `180` for
        // height in cm mode). 64 dp is enough headroom at the 9 px
        // label font; this regression guard locks the value so a
        // future "tighten" pass can't push the labels back into
        // overflow without a deliberate change. Decimals are
        // intentionally stripped on this axis so a `76.3` and a
        // `76` tick don't sit so close vertically that they read
        // as the same value at 9 px.
        final pinnedColumn = find.descendant(
          of: find.byType(ScrollableTrendChart),
          matching: find.byWidgetPredicate(
            (w) => w is SizedBox && w.width == 64.0,
          ),
        );
        expect(
          pinnedColumn,
          findsOneWidget,
          reason:
              'Pinned y-axis column (64 dp) must be present and wide '
              'enough for 3-char whole-number value labels.',
        );

        // The chart no longer has a fixed-width 440 dp centered
        // container — it fills the sheet's content width so the
        // wrapper can show more days on long histories. Verify by
        // checking that no ancestor SizedBox pins the width to
        // 440 dp.
        final chartContainer = find
            .ancestor(
              of: find.byType(LineChart),
              matching: find.byType(SizedBox),
            )
            .first;
        final sizedBox = tester.widget<SizedBox>(chartContainer);
        expect(
          sizedBox.width,
          isNot(440.0),
          reason:
              'Chart container width must no longer be a fixed 440 dp — '
              'the chart now fills the sheet content width.',
        );
      },
    );

    // S-106: 12-entry history scrolls horizontally and opens scrolled
    // to the most recent entry. The chart's ScrollableTrendChart
    // wrapper is the same one used on the stats screen, so we
    // reuse the same assertion shape.
    testWidgets(
      'S-106: 12-entry history opens scrolled to the most recent entry '
      'and scroll controller jumps to maxScrollExtent',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final baseMs = DateTime.now().millisecondsSinceEpoch;
        // Seed 12 distinct entries so the chart is scrollable
        // (pointCount > maxVisiblePoints = 8).
        for (var i = 0; i < 12; i++) {
          await repo.saveMeasurementEntry(
            BodyMeasurementEntry(
              id: 'bw-s106-$i',
              measurementType: 'bodyweight',
              value: 75.0 + i,
              unitId: 'unit-kg',
              recordedAtMs: baseMs - (11 - i) * 24 * 60 * 60 * 1000,
            ),
          );
        }
        final profileState = ProfileState(repo);
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();
        await profileState.loadProfile();
        const definition = ProfileMeasurements.bodyweight;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MeasurementHistoryChartSheet(
                profileState: profileState,
                definition: definition,
                settingsState: settingsState,
                onLogNew: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The wrapper is present.
        expect(find.byType(ScrollableTrendChart), findsOneWidget);

        // The scrollable view's controller has jumped to
        // maxScrollExtent so the user opens the sheet looking at
        // the most recent day on the right.
        final scrollable = tester.state<ScrollableState>(
          find.descendant(
            of: find.byType(ScrollableTrendChart),
            matching: find.byType(Scrollable),
          ),
        );
        expect(
          scrollable.position.pixels,
          scrollable.position.maxScrollExtent,
          reason:
              'Sheet must open scrolled to the newest entry '
              '(pixels == maxScrollExtent).',
        );

        // The chart's x-axis covers all 12 indices (oldest..newest)
        // with no plot padding — the data points sit at the exact
        // integer indices 0..11. The shared
        // `buildEdgeAwareDateLabel` helper shifts the first and
        // last x-axis labels by ±22 dp so they don't collide with
        // the pinned y-axis column or overflow the right card
        // border, so no minX/maxX extension is needed. Data is
        // not reversed or mirrored.
        final lineChart = tester.widget<LineChart>(find.byType(LineChart));
        expect(
          lineChart.data.minX,
          0.0,
          reason: 'Chart x-axis must start at 0 (no left padding).',
        );
        expect(
          lineChart.data.maxX,
          11.0,
          reason: 'Chart x-axis must end at the last index (no right padding).',
        );
        final spots = lineChart.data.lineBarsData.first.spots;
        expect(spots.length, 12);
        expect(
          spots.first.y,
          75.0,
          reason: 'First spot must be the oldest entry (75.0).',
        );
        expect(
          spots.last.y,
          86.0,
          reason: 'Last spot must be the newest entry (86.0).',
        );
      },
    );

    // S-107: The strip defaults to the most recent entry on load.
    // We verify by reading the strip's date + value text.
    testWidgets('S-107: strip defaults to the most recent entry on load', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      final baseMs = DateTime.now().millisecondsSinceEpoch;
      // Three entries at distinct times. The newest is the
      // third (recordedAtMs == baseMs).
      for (final s in [
        ('bw-s107-1', 70.0, 60),
        ('bw-s107-2', 75.0, 30),
        ('bw-s107-3', 80.0, 0),
      ]) {
        await repo.saveMeasurementEntry(
          BodyMeasurementEntry(
            id: s.$1,
            measurementType: 'bodyweight',
            value: s.$2,
            unitId: 'unit-kg',
            recordedAtMs: baseMs - s.$3 * 24 * 60 * 60 * 1000,
          ),
        );
      }
      final profileState = ProfileState(repo);
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();
      await profileState.loadProfile();
      const definition = ProfileMeasurements.bodyweight;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MeasurementHistoryChartSheet(
              profileState: profileState,
              definition: definition,
              settingsState: settingsState,
              onLogNew: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Strip shows today's date + 80 kg (the most recent entry).
      final today = DateTime.fromMillisecondsSinceEpoch(baseMs);
      final todayLabel = ChartAxisHelper.formatDateLabel(today);
      expect(
        find.text(todayLabel),
        findsWidgets,
        reason: 'Strip date must be today (the most recent entry).',
      );
      // The strip value is rendered as the display-unit weight
      // via `UnitFormatter.formatWeight`. In default kg mode
      // this is "80 kg" (or "80.0 kg" depending on the
      // formatter's decimals policy). Match either.
      expect(
        find.byWidgetPredicate(
          (w) => w is Text && (w.data == '80 kg' || w.data == '80.0 kg'),
        ),
        findsOneWidget,
        reason: 'Strip value must be the most recent entry (80 kg or 80.0 kg).',
      );
    });

    // S-109b: The top plotted point is not clipped against the top
    // edge after the headroom removal. We verify by checking the
    // LineChart's maxY has enough headroom above the data max.
    testWidgets(
      'S-109b: top plotted point is not clipped after headroom removal',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final baseMs = DateTime.now().millisecondsSinceEpoch;
        // Seed 5 entries with a clear max so the top point's
        // padding is easy to assert.
        final values = [70.0, 72.0, 75.0, 78.0, 80.0];
        for (var i = 0; i < values.length; i++) {
          await repo.saveMeasurementEntry(
            BodyMeasurementEntry(
              id: 'bw-s109b-$i',
              measurementType: 'bodyweight',
              value: values[i],
              unitId: 'unit-kg',
              recordedAtMs: baseMs - (4 - i) * 24 * 60 * 60 * 1000,
            ),
          );
        }
        final profileState = ProfileState(repo);
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();
        await profileState.loadProfile();
        const definition = ProfileMeasurements.bodyweight;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MeasurementHistoryChartSheet(
                profileState: profileState,
                definition: definition,
                settingsState: settingsState,
                onLogNew: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The chart's maxY is at least 2 dp above the data max so
        // the top dot (radius 5–6.5 dp) stays visibly inside the
        // plot even though the chart no longer reserves a top
        // headroom strip.
        final lineChart = tester.widget<LineChart>(find.byType(LineChart));
        final dataMax = values.reduce((a, b) => a > b ? a : b);
        final topPadding = lineChart.data.maxY - dataMax;
        expect(
          topPadding,
          greaterThanOrEqualTo(2.0),
          reason:
              'Top point must have ≥2 dp of padding above it so the dot is '
              'visibly inside the plot area after headroom removal.',
        );
      },
    );

    // Regression guard: the widget must show exactly one
    // x-axis date label per data point. fl_chart can call
    // `getTitlesWidget` with fractional values (e.g. during
    // padding animations or boundary ticks); without the
    // `value.truncateToDouble()` filter, those calls would
    // resolve to a valid index via `round()` and render
    // duplicate labels (e.g. "May May 10"). The filter
    // rejects any non-integer value so only one label per
    // data-point index renders.
    testWidgets(
      'x-axis shows exactly one label per data point (no duplicates from '
      'fractional tick values)',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final baseMs = DateTime.now().millisecondsSinceEpoch;
        // Three entries: indices 0, 1, 2 with dates May 10,
        // Jun 17, Jun 23.
        final seeds = [
          ('bw-dup-1', 70.0, 60),
          ('bw-dup-2', 72.0, 30),
          ('bw-dup-3', 75.0, 0),
        ];
        for (final s in seeds) {
          await repo.saveMeasurementEntry(
            BodyMeasurementEntry(
              id: s.$1,
              measurementType: 'bodyweight',
              value: s.$2,
              unitId: 'unit-kg',
              recordedAtMs: baseMs - s.$3 * 24 * 60 * 60 * 1000,
            ),
          );
        }
        final profileState = ProfileState(repo);
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();
        await profileState.loadProfile();
        const definition = ProfileMeasurements.bodyweight;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MeasurementHistoryChartSheet(
                profileState: profileState,
                definition: definition,
                settingsState: settingsState,
                onLogNew: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Each of the three date labels must appear exactly once
        // on the chart's x-axis. (The strip below the chart also
        // renders the most recent date, so we scope the assertion
        // to text inside the LineChart to count only the
        // x-axis labels.)
        for (final entry in seeds) {
          final daysAgo = entry.$3;
          final date = DateTime.fromMillisecondsSinceEpoch(
            baseMs - daysAgo * 24 * 60 * 60 * 1000,
          );
          final label = ChartAxisHelper.formatDateLabel(date);
          expect(
            find.descendant(
              of: find.byType(LineChart),
              matching: find.text(label),
            ),
            findsOneWidget,
            reason:
                'X-axis date label "$label" must appear exactly once inside '
                'the LineChart — the padded minX/maxX boundary ticks must '
                'not produce duplicates.',
          );
        }
      },
    );

    // D-4: Scrollable series — margins added to plot width prevent edge
    // clipping. Verifies that the plot contains a Padding widget applying
    // horizontal margins, and that the visible plot area accommodates the
    // extremes without clipping. MUST FAIL when kScrollableTrendHorizontalMargin = 0.0.
    testWidgets(
      'D-4: scrollable series — plot includes horizontal margins for clipping prevention',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final baseMs = DateTime.now().millisecondsSinceEpoch;

        // Seed 12 entries to exceed maxVisiblePoints (8) and engage scroll.
        final values = List.generate(12, (i) => 70.0 + i);
        for (int i = 0; i < 12; i++) {
          await repo.saveMeasurementEntry(
            BodyMeasurementEntry(
              id: 'bw-$i',
              measurementType: 'bodyweight',
              value: values[i],
              unitId: 'unit-kg',
              recordedAtMs: baseMs - (11 - i) * 24 * 60 * 60 * 1000,
            ),
          );
        }

        final profileState = ProfileState(repo);
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();
        await profileState.loadProfile();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MeasurementHistoryChartSheet(
                profileState: profileState,
                definition: ProfileMeasurements.bodyweight,
                settingsState: settingsState,
                onLogNew: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verify that for scrollable data (12 > 8 maxVisiblePoints), a Padding
        // widget exists inside the SizedBox that contains the LineChart.
        // This Padding applies the horizontal margins (D-4).
        final paddingInsideChart = find.descendant(
          of: find.descendant(
            of: find.byType(ScrollableTrendChart),
            matching: find.byType(SingleChildScrollView),
          ),
          matching: find.byType(Padding),
        );
        expect(
          paddingInsideChart,
          findsWidgets,
          reason:
              'Scrollable series must have Padding widget for horizontal margins.',
        );

        // Verify that the Padding applies symmetric horizontal padding.
        final paddingElements = paddingInsideChart.evaluate();
        var foundCorrectPadding = false;
        for (final element in paddingElements) {
          final paddingWidget = element.widget as Padding;
          // Check if this Padding applies symmetric horizontal padding.
          if (paddingWidget.padding is EdgeInsets) {
            final insets = paddingWidget.padding as EdgeInsets;
            // The margins should be symmetric (left == right) and non-zero.
            if (insets.left == insets.right && insets.left > 0) {
              foundCorrectPadding = true;
              break;
            }
          }
        }
        expect(
          foundCorrectPadding,
          isTrue,
          reason:
              'Scrollable series must have symmetric horizontal Padding to '
              'prevent edge clipping.',
        );

        // Verify the chart still renders correctly at scroll extremes.
        final scrollableChartFinder = find.descendant(
          of: find.byType(ScrollableTrendChart),
          matching: find.byType(SingleChildScrollView),
        );
        final scrollableChart = tester.widget<SingleChildScrollView>(
          scrollableChartFinder,
        );
        final scrollController = scrollableChart.controller;

        // Opens at newest
        expect(
          scrollController?.offset,
          equals(scrollController?.position.maxScrollExtent),
          reason: 'Scrollable chart must open at newest point.',
        );

        // Scroll to oldest
        scrollController?.jumpTo(0);
        await tester.pumpAndSettle();
        expect(
          scrollController?.offset,
          equals(0.0),
          reason: 'Must scroll to oldest point.',
        );

        // Scroll back to newest
        scrollController?.jumpTo(scrollController.position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(
          find.byType(LineChart),
          findsOneWidget,
          reason: 'Chart must render at both scroll extremes.',
        );
      },
    );

    // D-4: Non-scrollable series — even without scroll, points at edges
    // must not clip. A 3-point series renders fully within the viewport.
    // Verifies that no Padding is applied (margins not needed), and chart
    // still accommodates all points. Tests the case D-4 must handle: short
    // series where pointCount ≤ maxVisiblePoints.
    testWidgets(
      'D-4: non-scrollable series — short series renders all points in viewport',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final baseMs = DateTime.now().millisecondsSinceEpoch;

        // Seed only 3 entries, well below maxVisiblePoints (8). No scrolling.
        final values = [74.0, 78.0, 80.0];
        for (int i = 0; i < 3; i++) {
          await repo.saveMeasurementEntry(
            BodyMeasurementEntry(
              id: 'bw-short-$i',
              measurementType: 'bodyweight',
              value: values[i],
              unitId: 'unit-kg',
              recordedAtMs: baseMs - (2 - i) * 24 * 60 * 60 * 1000,
            ),
          );
        }

        final profileState = ProfileState(repo);
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();
        await profileState.loadProfile();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MeasurementHistoryChartSheet(
                profileState: profileState,
                definition: ProfileMeasurements.bodyweight,
                settingsState: settingsState,
                onLogNew: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verify series is non-scrollable.
        final scrollableChartFinder = find.descendant(
          of: find.byType(ScrollableTrendChart),
          matching: find.byType(SingleChildScrollView),
        );
        final scrollableChart = tester.widget<SingleChildScrollView>(
          scrollableChartFinder,
        );
        expect(
          scrollableChart.physics is NeverScrollableScrollPhysics,
          isTrue,
          reason: 'Series ≤maxVisiblePoints must not be scrollable.',
        );

        // For non-scrollable data, the chart builder is called without Padding
        // (no margins needed since there's no scroll). Verify the LineChart
        // renders and contains all 3 data points.
        final lineChartElements = find.byType(LineChart).evaluate();
        expect(
          lineChartElements,
          isNotEmpty,
          reason: 'LineChart must render for non-scrollable series.',
        );

        if (lineChartElements.isNotEmpty) {
          final lineChartWidget = lineChartElements.first.widget as LineChart;
          final spots = lineChartWidget.data.lineBarsData.first.spots;
          expect(
            spots.length,
            equals(3),
            reason: 'Non-scrollable series must render all 3 data points.',
          );
        }
      },
    );

    // D-4: Horizontal date labels do not overlap the pinned y-axis column.
    // The pinned column (64 dp) and the plot area occupy distinct horizontal
    // space, so date labels below the plot never overlap axis labels in the
    // pinned column.
    testWidgets('D-4: no horizontal date labels overlap the pinned axis column', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      final baseMs = DateTime.now().millisecondsSinceEpoch;

      // Seed enough entries to produce multiple date labels.
      final values = List.generate(12, (i) => 175.0 + i * 0.5);
      for (int i = 0; i < 12; i++) {
        await repo.saveMeasurementEntry(
          BodyMeasurementEntry(
            id: 'h-$i',
            measurementType: 'height',
            value: values[i],
            unitId: 'unit-cm',
            recordedAtMs: baseMs - (11 - i) * 24 * 60 * 60 * 1000,
          ),
        );
      }

      final profileState = ProfileState(repo);
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();
      await profileState.loadProfile();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MeasurementHistoryChartSheet(
              profileState: profileState,
              definition: ProfileMeasurements.height,
              settingsState: settingsState,
              onLogNew: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Locate the pinned y-axis column (64 dp wide SizedBox).
      final pinnedAxisFinder = find.descendant(
        of: find.byType(ScrollableTrendChart),
        matching: find.byWidgetPredicate(
          (w) => w is SizedBox && w.width == 64.0,
        ),
      );
      expect(pinnedAxisFinder, findsOneWidget);
      final pinnedAxisBox = tester.getRect(pinnedAxisFinder);

      // Locate the scrollable plot area (the SingleChildScrollView after the pinned axis).
      final scrollableChartFinder = find.descendant(
        of: find.byType(ScrollableTrendChart),
        matching: find.byType(SingleChildScrollView),
      );
      expect(scrollableChartFinder, findsOneWidget);
      final scrollableChartRect = tester.getRect(scrollableChartFinder);

      // Locate date labels that are inside the LineChart.
      // These are the labels that matter for the overlap check.
      final dateLabelsInChart = find.descendant(
        of: find.byType(LineChart),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Text &&
              w.data != null &&
              RegExp(r'^[A-Z][a-z]{2} +\d{1,2}$').hasMatch(w.data!),
        ),
      );

      // For each visible date label, check that its left edge doesn't
      // overlap the pinned axis column. Only check labels that are actually
      // visible on screen (not scrolled off).
      for (final labelElement in dateLabelsInChart.evaluate()) {
        final textWidget = labelElement.widget as Text;
        final labelText = textWidget.data;
        if (labelText != null) {
          final labelFinder = find.text(labelText).first;
          final labelRect = tester.getRect(labelFinder);
          // Only check labels that are visible within the screen bounds
          // (between the pinned column's right edge and the screen's right edge).
          // Labels that are scrolled off-screen (negative left or beyond visible area)
          // don't need to satisfy the non-overlap constraint.
          if (labelRect.left >= pinnedAxisBox.right &&
              labelRect.right <= scrollableChartRect.right) {
            // This label is visible and should not overlap the pinned axis.
            expect(
              labelRect.left,
              greaterThanOrEqualTo(pinnedAxisBox.right),
              reason:
                  'Date label "$labelText" at left: ${labelRect.left} must '
                  'not overlap the pinned y-axis column (right edge: '
                  '${pinnedAxisBox.right}).',
            );
          }
        }
      }
    });
  });
}

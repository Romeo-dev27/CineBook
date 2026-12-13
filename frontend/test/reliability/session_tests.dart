part of '../reliability_test.dart';

void _sessionMauvaisMotDePasse() {
  test(
    'mauvais mot de passe : ni déconnexion ni « session expirée »',
    () async {
      final backend = Backend();
      var reject = false;
      await withClient(
        (r) async => reject
            ? json_({'detail': 'Identifiants incorrects.'}, 401)
            : backend(r),
        () async {
          final auth = await signedIn();
          reject = true;
          final error = await failure(auth.login('test@example.test', 'faux'));
          expect(error.kind, ApiErrorKind.unauthorized);
          expect(error.message, 'Identifiants incorrects.');
          expect(auth.isAuthenticated, isTrue);
          expect(auth.takeNotice(), isNull);
        },
      );
    },
  );
  test('plusieurs 401 simultanés : une seule déconnexion', () async {
    final backend = Backend();
    var reject = false;
    await withClient(
      (r) async => reject ? json_(expired, 401) : backend(r),
      () async {
        final auth = await signedIn();
        var logouts = 0;
        auth.addListener(() {
          if (!auth.isAuthenticated && auth.takeNotice() != null) logouts++;
        });
        reject = true;
        await Future.wait([
          failure(auth.fetchProfile()),
          failure(auth.fetchViewingHistory()),
          failure(auth.fetchPreferenceRecommendations()),
        ]);
        expect(auth.isAuthenticated, isFalse);
        expect(logouts, 1);
      },
    );
  });
  test('401 sur l’administration : déconnexion', () async {
    final backend = Backend();
    await withClient(
      (r) async =>
          r.url.path.contains('/admin/') ? json_(expired, 401) : backend(r),
      () async {
        final auth = await signedIn();
        final error = await failure(AdminService(auth).getOverview());
        expect(error.kind, ApiErrorKind.sessionExpired);
        expect(auth.isAuthenticated, isFalse);
      },
    );
  });
}

void _session401DunAncienJeton() {
  test('401 d’un ancien jeton après une nouvelle connexion', () async {
    final backend = Backend();
    final late_ = Completer<http.Response>();
    await withClient(
      (r) => r.url.path.endsWith('/profile') ? late_.future : backend(r),
      () async {
        final auth = await signedIn();
        final pending = failure(auth.fetchProfile());
        await auth.login('test@example.test', testPassword);
        late_.complete(json_(expired, 401));
        expect((await pending).kind, ApiErrorKind.sessionChanged);
        expect(auth.token, '$sessionToken-2');
        expect(auth.takeNotice(), isNull);
      },
    );
  });
  test('401 d’un jeton remplacé par un changement de mot de passe', () async {
    final backend = Backend();
    final late_ = Completer<http.Response>();
    await withClient(
      (r) async {
        if (r.url.path.endsWith('/change-password')) {
          return json_({'access_token': renewedToken});
        }
        if (r.url.path.endsWith('/profile')) return late_.future;
        return backend(r);
      },
      () async {
        final auth = await signedIn();
        final pending = failure(auth.fetchProfile());
        await auth.changePassword(
          currentPassword: testPassword,
          newPassword: otherPassword,
        );
        late_.complete(json_(expired, 401));
        await pending;
        expect(auth.token, renewedToken);
      },
    );
  });
}

void _sessionReponsesTardivesApresDeconnexion() {
  test('réponses tardives après déconnexion ignorées', () async {
    final backend = Backend();
    final profile = Completer<http.Response>();
    final watchlist = Completer<http.Response>();
    var hold = false;
    await withClient(
      (r) async {
        if (hold && r.url.path.endsWith('/profile')) return profile.future;
        if (hold && r.url.path.endsWith('/watchlist')) {
          return watchlist.future;
        }
        return backend(r);
      },
      () async {
        final auth = await signedIn();
        hold = true;
        final first = failure(auth.fetchProfile());
        final second = failure(auth.refreshWatchlist());
        auth.logout();
        profile.complete(json_(user));
        watchlist.complete(json_([watchlistItem(7)]));
        await first;
        await second;
        expect(auth.currentUser, isNull);
        expect(auth.watchlist, isEmpty);
        expect(auth.watchlistedMovieIds, isEmpty);
        expect(auth.watchlistLoadFailed, isFalse);
      },
    );
  });
  test('connexion réussie malgré l’échec de la Watchlist', () async {
    final backend = Backend();
    var fail = true;
    await withClient(
      (r) async {
        if (!r.url.path.endsWith('/watchlist')) return backend(r);
        if (fail) throw http.ClientException('Failed to fetch', r.url);
        return json_([watchlistItem(7)]);
      },
      () async {
        final auth = await signedIn();
        expect(auth.isAuthenticated, isTrue);
        expect(auth.watchlistLoadFailed, isTrue);
        expect(auth.takeNotice(), contains('Watchlist'));
        fail = false;
        await auth.retryWatchlist();
        expect(auth.watchlistLoadFailed, isFalse);
        expect(auth.watchlistedMovieIds, {7});
      },
    );
  });
}

void _sessionSessionExpireeLutilisateurEst() {
  testWidgets('session expirée : l’utilisateur est prévenu', (tester) async {
    viewport(tester);
    final backend = Backend();
    await withClient(
      (r) async =>
          r.url.path.endsWith('/profile') ? json_(expired, 401) : backend(r),
      () async {
        await tester.pumpWidget(const CineBookApp());
        await frames(tester);
        await tester.tap(find.text('Connexion'));
        await frames(tester);
        await tester.enterText(find.byType(TextField).last, testPassword);
        await tester.enterText(
          find.widgetWithText(TextField, 'Adresse Email'),
          'test@example.test',
        );
        await tester.tap(find.text('SE CONNECTER'));
        await frames(tester);
        await tester.tap(find.byTooltip('test@example.test'));
        await frames(tester);
        await tester.tap(find.text('Mon Profil'));
        await frames(tester);
        await frames(tester);
        expect(find.text(AuthService.sessionExpiredMessage), findsOneWidget);
        expect(
          find.text('Connectez-vous pour accéder à votre profil.'),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}

void _sessionTests() {
  _sessionMauvaisMotDePasse();
  _session401DunAncienJeton();
  _sessionReponsesTardivesApresDeconnexion();
  _sessionSessionExpireeLutilisateurEst();
}

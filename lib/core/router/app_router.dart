import 'package:go_router/go_router.dart';

import '../../presentation/pages/main_shell.dart';
import '../../presentation/pages/clean_page.dart';
import '../../presentation/pages/share_page.dart';

final appRouter = GoRouter(
  initialLocation: '/home',
  routes: [
    GoRoute(path: '/home', builder: (context, state) => const MainShell()),
    GoRoute(path: '/clean', builder: (context, state) => const CleanPage()),
    GoRoute(path: '/share', builder: (context, state) => const SharePage()),
  ],
);

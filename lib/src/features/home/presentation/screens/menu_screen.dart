import 'package:flutter/material.dart';

class MenuScreen extends StatelessWidget {
  const MenuScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final navigator = Navigator.of(context);

    Future<void> navigate(String route) async {
      navigator.pop();
      await Future.microtask(() {
        navigator.pushNamed(route);
      });
    }

    return Drawer(
      backgroundColor: const Color(0xFFF6F4F1),
      child: SafeArea(
        child: _MenuContent(
          onClose: () => navigator.pop(),
          onNavigate: navigate,
        ),
      ),
    );
  }
}

class MenuPage extends StatelessWidget {
  const MenuPage({super.key});

  @override
  Widget build(BuildContext context) {
    final navigator = Navigator.of(context);

    Future<void> navigate(String route) async {
      if (route == '/home') {
        navigator.pushReplacementNamed('/home');
        return;
      }
      await navigator.pushNamed(route);
    }

    void close() {
      if (navigator.canPop()) {
        navigator.pop();
      } else {
        navigator.pushReplacementNamed('/home');
      }
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF6F4F1),
      appBar: AppBar(
        title: const Text('Menú'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded),
          onPressed: close,
        ),
      ),
      body: SafeArea(
        child: _MenuContent(
          onClose: close,
          onNavigate: navigate,
        ),
      ),
    );
  }
}

class _MenuContent extends StatelessWidget {
  const _MenuContent({
    required this.onClose,
    required this.onNavigate,
  });

  final VoidCallback onClose;
  final Future<void> Function(String route) onNavigate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    Future<void> goTo(String route) async {
      await onNavigate(route);
    }

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
      children: [
        _MenuHeader(theme: theme),
        const SizedBox(height: 24),
        _MenuTile(
          icon: Icons.home_rounded,
          text: 'Inicio',
          onTap: onClose,
        ),
        _MenuTile(
          icon: Icons.search_rounded,
          text: 'Buscar restaurante',
          onTap: () {},
        ),
        _MenuTile(
          icon: Icons.list_alt_rounded,
          text: 'Mis reservas',
          onTap: () {},
        ),
        _MenuTile(
          icon: Icons.location_on_rounded,
          text: 'Mi ubicación',
          onTap: () => goTo('/my-location'),
        ),
        _MenuTile(
          icon: Icons.calendar_month_rounded,
          text: 'Generar reserva',
          onTap: () {},
        ),
        _MenuTile(
          icon: Icons.chat_bubble_outline_rounded,
          text: 'Opiniones',
          onTap: () {},
        ),
        _MenuTile(
          icon: Icons.mail_outline_rounded,
          text: 'Notificaciones',
          trailing: _NotificationDot(color: theme.colorScheme.error),
          onTap: () {},
        ),
        const SizedBox(height: 32),
        _MenuTile(
          icon: Icons.logout_rounded,
          text: 'Cerrar sesión',
          onTap: () {},
        ),
      ],
    );
  }
}

class _MenuTile extends StatelessWidget {
  const _MenuTile({
    required this.icon,
    required this.text,
    required this.onTap,
    this.trailing,
  });

  final IconData icon;
  final String text;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      color: theme.colorScheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        leading: Icon(icon, color: theme.colorScheme.primary),
        title: Text(
          text,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        trailing: trailing ??
            const Icon(
              Icons.arrow_forward_ios_rounded,
              size: 18,
            ),
        onTap: onTap,
      ),
    );
  }
}

class _MenuHeader extends StatelessWidget {
  const _MenuHeader({required this.theme});

  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        CircleAvatar(
          radius: 48,
          backgroundColor: theme.colorScheme.primary.withOpacity(0.1),
          child: Icon(
            Icons.person_outline_rounded,
            color: theme.colorScheme.primary,
            size: 48,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Hola, Sittara Lover',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '¿Listo para encontrar tu próxima mesa?',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _NotificationDot extends StatelessWidget {
  const _NotificationDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        const Icon(Icons.arrow_forward_ios_rounded, size: 18),
        Positioned(
          right: -6,
          top: -4,
          child: Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ],
    );
  }
}
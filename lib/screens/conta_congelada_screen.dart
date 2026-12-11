import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class ContaCongeladaScreen extends StatelessWidget {
  const ContaCongeladaScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_clock_outlined, size: 64, color: AppColors.roxo),
              const SizedBox(height: 20),
              const Text('Sua história está preservada', textAlign: TextAlign.center, style: TextStyle(color: AppColors.roxo, fontSize: 24, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              const Text('A conta está congelada, mas o arquivo protegido da sua história foi mantido. A recuperação será disponibilizada em uma próxima etapa.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.textoSuave)),
              const SizedBox(height: 24),
              OutlinedButton(onPressed: null, child: const Text('Recuperação disponível na M.12')),
            ],
          ),
        ),
      ),
    );
  }
}

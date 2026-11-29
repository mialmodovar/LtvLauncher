/*
 * FLauncher
 * Copyright (C) 2026 LeanBitLab
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:flauncher/models/app.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flauncher/providers/settings_service.dart';
import 'focusable_settings_tile.dart';

class StartupAppPage extends StatelessWidget {
  static const String routeName = "startup_app_panel";

  const StartupAppPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settingsService = context.watch<SettingsService>();
    final appsService = context.watch<AppsService>();
    final selected = settingsService.startupApp;

    // All installed apps sorted alphabetically
    final allApps = List<App>.from(appsService.applications)
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    return Column(
      children: [
        Text('Start-up app', style: theme.textTheme.titleLarge),
        const Divider(),
        Expanded(
          child: ListView(
            children: [
              FocusableSettingsTile(
                autofocus: selected.isEmpty,
                leading: Icon(
                  selected.isEmpty ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                  color: selected.isEmpty ? theme.colorScheme.secondary : Colors.grey,
                ),
                title: Text('None', style: theme.textTheme.bodyMedium),
                onPressed: () => settingsService.setStartupApp(""),
              ),
              ...allApps.map((app) {
                final isSelected = app.packageName == selected;
                return FocusableSettingsTile(
                  autofocus: isSelected,
                  leading: Icon(
                    isSelected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                    color: isSelected ? theme.colorScheme.secondary : Colors.grey,
                  ),
                  title: Row(
                    children: [
                      FutureBuilder<Uint8List>(
                        future: appsService.getAppIcon(app.packageName),
                        builder: (context, snapshot) {
                          if (snapshot.hasData && snapshot.data!.isNotEmpty) {
                            return ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: Image.memory(
                                snapshot.data!,
                                width: 32,
                                height: 32,
                                fit: BoxFit.cover,
                              ),
                            );
                          }
                          return const Icon(Icons.tv, size: 32);
                        },
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: Text(app.name, style: theme.textTheme.bodyMedium)),
                    ],
                  ),
                  onPressed: () => settingsService.setStartupApp(app.packageName),
                );
              }),
            ],
          ),
        ),
      ],
    );
  }
}

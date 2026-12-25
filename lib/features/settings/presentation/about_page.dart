import 'package:flutter/material.dart';

import '../../../core/app_info.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/settings_section.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('关于')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: Space.xxl),
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(
                Space.xl, Space.xl, Space.xl, Space.l),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(Radii.l),
                      child: Image.asset(
                        'assets/brand/icon.png',
                        width: 64,
                        height: 64,
                        fit: BoxFit.cover,
                        semanticLabel: 'KOMO 扣墨阅读器',
                      ),
                    ),
                    const SizedBox(width: Space.l),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('KOMO', style: context.texts.titleLarge),
                        Text(
                          '版本 $kAppVersion · 开源',
                          style: context.texts.labelSmall?.copyWith(
                            color: context.colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: Space.l),
                Text(
                  '纯净、极简、轻量、美观、现代的本地小说阅读器。'
                  '支持本地 TXT / EPUB 解析、legado 书源与高度可定制的阅读体验。',
                  style: context.texts.bodySmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                    height: 1.7,
                  ),
                ),
              ],
            ),
          ),
          const SettingsSection(
            title: '产品',
            children: <Widget>[
              SettingsValueTile(
                  title: '中文名', value: '扣墨', subtitle: '仅用于文档、关于页与安装包描述'),
              SettingsValueTile(
                  title: '开源许可', value: 'MIT License', subtitle: '可自由使用、修改与分发'),
              SettingsValueTile(
                  title: '隐私', value: '无账号 · 无上传', subtitle: '所有数据保存在本机'),
            ],
          ),
          const SettingsSection(
            title: '技术',
            children: <Widget>[
              SettingsValueTile(title: '框架', value: 'Flutter / Dart 3'),
              SettingsValueTile(title: '状态管理', value: 'Riverpod'),
              SettingsValueTile(title: '路由', value: 'go_router'),
              SettingsValueTile(title: '结构化存储', value: 'SQLite (sqflite)'),
              SettingsValueTile(
                  title: '规则引擎', value: 'CSS · JSONPath · 正则 · JS 沙箱'),
            ],
          ),
          Padding(
            padding: const EdgeInsets.all(Space.l),
            child: Text(
              'KOMO 不对书源内容的合法性负责；请仅使用你有权阅读的内容。',
              style: context.texts.labelSmall?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
            ),
          ),
          const SettingsSection(
            title: '第三方依赖',
            children: <Widget>[
              SettingsValueTile(
                  title: '依赖清单',
                  value: 'DEPENDENCIES.md',
                  subtitle: '完整依赖与版本锁定说明'),
              SettingsValueTile(
                  title: '书源兼容性',
                  value: 'SOURCE_COMPAT.md',
                  subtitle: 'legado 规则兼容范围声明'),
            ],
          ),
        ],
      ),
    );
  }
}

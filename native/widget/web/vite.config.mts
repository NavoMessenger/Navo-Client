import { widgetSandbox } from '../../../.dart_tool/telegram-widget-sdk/packages/core/vite';
import { fileURLToPath } from 'node:url';
export default {
  root: fileURLToPath(new URL('.', import.meta.url)),
  base: './',
  plugins: [widgetSandbox()],
  build: { outDir: '../../../assets/telegram_widget', emptyOutDir: true, target: 'es2022' },
};
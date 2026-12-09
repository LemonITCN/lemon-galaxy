import { app } from '../../model/AppModel';
import { Route } from '../../model/Navigator';

/** 扫一扫：其他设备上的登录二维码 → 确认登录（打开应用内扫码页，与安卓一致）。 */
export function scanLoginCode(): void {
  app.nav.push(Route.qrScan());
}

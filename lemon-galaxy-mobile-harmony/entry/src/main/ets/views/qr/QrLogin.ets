import { scanBarcode, scanCore } from '@kit.ScanKit';
import { promptAction } from '@kit.ArkUI';
import { QrScanJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { t } from '../../core/I18n';
import { errorText } from '../../core/Core';
import { normalizedLoginCode } from '../../core/Links';
import { platformName } from '../hosts/HostsView';

/** 扫一扫：其他设备上的登录二维码 → 确认登录（系统扫码界面，不需要相机权限）。 */
export function scanLoginCode(): void {
  const ctx = app.context;
  const c = app.client;
  if (ctx === null || c === null) {
    return;
  }
  const opts: scanBarcode.ScanOptions = { scanTypes: [scanCore.ScanType.QR_CODE], enableMultiMode: false, enableAlbum: true };
  scanBarcode.startScanForResult(ctx, opts).then(async (r: scanBarcode.ScanResult) => {
    const code = normalizedLoginCode(r.originalValue);
    if (code === null) {
      app.showToast(t('qr_scan_not_ours'), true);
      return;
    }
    let info: QrScanJs;
    try {
      info = await c.qrScan(code);
    } catch (e) {
      app.showToast(errorText(e), true);
      return;
    }
    const kind = info.deviceKind === 'worker' ? t('qr_kind_worker') : (info.deviceKind === 'mobile' ? t('qr_kind_mobile') : t('qr_kind_control'));
    const lines = [
      info.deviceName + ' · ' + kind,
      t('qr_field_system') + '：' + platformName(info.platform) + ' ' + info.osVersion,
      t('qr_field_ip') + '：' + info.ip,
      '',
      info.grantsControl ? t('qr_grants_control') : t('qr_grants_login'),
    ];
    const res = await promptAction.showDialog({
      title: t('qr_confirm_title'),
      message: lines.join('\n'),
      buttons: [
        { text: t('cancel'), color: '#8E8E93' },
        { text: t('qr_approve'), color: '#0088FF' },
      ]
    });
    try {
      if (res.index === 1) {
        await c.qrApprove();
        app.showToast(t('qr_approved'));
      } else {
        await c.qrReject();
        app.showToast(t('qr_cancelled'));
      }
    } catch (e) {
      app.showToast(errorText(e), true);
    }
  }).catch(() => {
    // 取消扫码
  });
}

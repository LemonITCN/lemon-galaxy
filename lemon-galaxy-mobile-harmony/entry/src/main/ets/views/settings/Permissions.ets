import { abilityAccessCtrl, bundleManager, common, Permissions, Want } from '@kit.AbilityKit';
import { userAuth } from '@kit.UserAuthenticationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { app } from '../../model/AppModel';
import { prefs } from '../../model/Prefs';

/*
 * 设置 - 系统权限（安卓 app/AppPermissions.kt）：只列真正要用户授权、而且本应用声明了的运行时权限。
 *  - 相机：扫一扫（扫码登录）、登录页扫服务器地址；
 *  - 麦克风：语音输入（module.json5 里声明了才列）。
 * 安卓的「安装未知应用」鸿蒙没有（更新走华为应用市场）。
 */

export const CAMERA: Permissions = 'ohos.permission.CAMERA';
export const MICROPHONE: Permissions = 'ohos.permission.MICROPHONE';

export enum PermStatus {
  GRANTED = 0,
  /** 没授权，可以直接弹系统权限框 */
  REQUEST = 1,
  /** 没授权，申请过被拒：只能在系统的二次授权框 / 设置里开 */
  SETTINGS = 2
}

/** 面容 / 指纹（应用锁用）的状态：鸿蒙不用申请，显示可用 / 未设置 / 不支持（三端一致；NONE 与 UNAVAILABLE 都显示「不支持」）。 */
export enum BiometricStatus {
  /** 设备没有面容也没有指纹 */
  NONE = 0,
  AVAILABLE = 1,
  /** 支持但还没录入 */
  NOT_ENROLLED = 2,
  UNAVAILABLE = 3
}

function biometricOf(type: userAuth.UserAuthType): BiometricStatus {
  try {
    userAuth.getAvailableStatus(type, userAuth.AuthTrustLevel.ATL1);
    return BiometricStatus.AVAILABLE;
  } catch (e) {
    const code = (e as BusinessError).code;
    if (code === userAuth.UserAuthResultCode.TYPE_NOT_SUPPORT) {
      return BiometricStatus.NONE;
    }
    return code === userAuth.UserAuthResultCode.NOT_ENROLLED ? BiometricStatus.NOT_ENROLLED : BiometricStatus.UNAVAILABLE;
  }
}

/** 面容、指纹取较好的那个（有一个可用就算可用）。 */
export function biometricStatus(): BiometricStatus {
  const a = biometricOf(userAuth.UserAuthType.FACE);
  const b = biometricOf(userAuth.UserAuthType.FINGERPRINT);
  const rank = (s: BiometricStatus): number => s === BiometricStatus.AVAILABLE ? 3 : (s === BiometricStatus.NOT_ENROLLED ? 2 : (s === BiometricStatus.UNAVAILABLE ? 1 : 0));
  return rank(a) >= rank(b) ? a : b;
}

export class PermItem {
  name: Permissions;
  status: PermStatus;

  constructor(name: Permissions, status: PermStatus) {
    this.name = name;
    this.status = status;
  }
}

function asked(p: Permissions): boolean {
  return p === CAMERA ? prefs.cameraAsked : prefs.micAsked;
}

function markAsked(p: Permissions): void {
  if (p === CAMERA) {
    prefs.setCameraAsked(true);
  } else {
    prefs.setMicAsked(true);
  }
}

/** 本应用的系统设置页（权限在里面）。 */
export function openAppSettings(): void {
  const ctx = app.context;
  if (ctx === null) {
    return;
  }
  const want: Want = {
    bundleName: 'com.huawei.hmos.settings',
    abilityName: 'com.huawei.hmos.settings.MainAbility',
    uri: 'application_info_entry',
    parameters: { pushParams: ctx.abilityInfo.bundleName }
  };
  ctx.startAbility(want).catch(() => {});
}

/** 面容 / 指纹还没录入时：打开系统设置的「生物识别和密码」页（打不开就打开设置首页）。 */
export function openBiometricSettings(): void {
  const ctx = app.context;
  if (ctx === null) {
    return;
  }
  const want: Want = {
    bundleName: 'com.huawei.hmos.settings',
    abilityName: 'com.huawei.hmos.settings.MainAbility',
    uri: 'biometrics_and_password'
  };
  ctx.startAbility(want).catch(() => {
    ctx.startAbility({ bundleName: 'com.huawei.hmos.settings', abilityName: 'com.huawei.hmos.settings.MainAbility' }).catch(() => {});
  });
}

@ObservedV2
export class PermissionsState {
  @Trace items: PermItem[] = [];
  @Trace biometric: BiometricStatus = BiometricStatus.NONE;
  private tokenId: number = 0;
  private declared: string[] = [];
  private loaded: boolean = false;
  private listening: boolean = false;

  private load(): void {
    if (this.loaded) {
      return;
    }
    this.loaded = true;
    try {
      const info = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION | bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_REQUESTED_PERMISSION);
      this.tokenId = info.appInfo.accessTokenId;
      this.declared = info.reqPermissionDetails.map((d: bundleManager.ReqPermissionDetail) => d.name);
    } catch (e) {
      this.declared = [];
    }
  }

  /** 回到前台时重新读（在系统设置里改了权限）。 */
  private listen(): void {
    const ctx = app.context;
    if (this.listening || ctx === null) {
      return;
    }
    this.listening = true;
    try {
      ctx.getApplicationContext().on('applicationStateChange', {
        onApplicationForeground: () => this.refresh(),
        onApplicationBackground: () => {}
      });
    } catch (e) {
      // 拿不到前后台事件：只在打开页面时刷新
    }
  }

  granted(p: Permissions): boolean {
    this.load();
    if (this.tokenId === 0) {
      return false;
    }
    try {
      return abilityAccessCtrl.createAtManager().checkAccessTokenSync(this.tokenId, p) ===
        abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (e) {
      return false;
    }
  }

  refresh(): void {
    this.load();
    this.listen();
    const out: PermItem[] = [];
    for (const p of [CAMERA, MICROPHONE]) {
      if (!this.declared.includes(p)) {
        continue;
      }
      const st = this.granted(p) ? PermStatus.GRANTED : (asked(p) ? PermStatus.SETTINGS : PermStatus.REQUEST);
      out.push(new PermItem(p, st));
    }
    this.items = out;
    this.biometric = biometricStatus();
  }

  /** 还没允许的个数（设置首页「隐私与权限」一行）。 */
  missing(): number {
    return this.items.filter((i: PermItem) => i.status !== PermStatus.GRANTED).length;
  }

  /**
   * 申请一项权限：没问过弹系统权限框；拒绝过弹系统的二次授权框（不行再跳系统设置）。
   * 返回最后是否已授权。
   */
  async request(p: Permissions): Promise<boolean> {
    const ctx: common.UIAbilityContext | null = app.context;
    if (ctx === null) {
      return false;
    }
    const at = abilityAccessCtrl.createAtManager();
    if (this.granted(p)) {
      return true;
    }
    if (!asked(p)) {
      try {
        const r = await at.requestPermissionsFromUser(ctx, [p]);
        markAsked(p);
        this.refresh();
        if (r.authResults.length > 0 && r.authResults[0] === 0) {
          return true;
        }
        // 以前被拒过、系统没弹框：直接走二次授权
        if (r.dialogShownResults !== undefined && r.dialogShownResults.length > 0 && r.dialogShownResults[0]) {
          return false;
        }
      } catch (e) {
        markAsked(p);
      }
    }
    try {
      const st = await at.requestPermissionOnSetting(ctx, [p]);
      this.refresh();
      return st.length > 0 && st[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (e) {
      openAppSettings();
      return false;
    }
  }
}

export const permissions: PermissionsState = new PermissionsState();

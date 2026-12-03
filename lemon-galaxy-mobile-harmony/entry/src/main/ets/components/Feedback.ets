import { userAuth } from '@kit.UserAuthenticationKit';
import { app } from '../model/AppModel';
import { theme, Type } from '../theme/Theme';
import { Lucide } from '../theme/Lucide';
import { t } from '../core/I18n';
import { Icon } from './Icon';
import { CapsuleButton, ButtonKind } from './Controls';
import galaxy from 'libgalaxy.so';

/** 提示条：顶部居中玻璃胶囊，左侧成功（绿勾）/ 错误（红叹号）图标；点一下收起。 */
@ComponentV2
export struct ToastHost {
  build() {
    Column() {
      if (app.toast !== null) {
        Row({ space: 8 }) {
          Icon({
            d: app.toast.error ? Lucide.circleAlert : Lucide.circleCheck,
            iconSize: 18,
            weight: 2.2,
            color: app.toast.error ? theme.c.red : theme.c.green
          })
          Text(app.toast.text)
            .fontSize(Type.subheadline)
            .fontWeight(FontWeight.Medium)
            .fontColor(theme.c.label)
            .maxLines(3)
            .flexShrink(1)
        }
        .padding({ left: 16, right: 18, top: 11, bottom: 11 })
        .borderRadius(24)
        .backgroundColor(theme.c.glassTint)
        .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
        .border({ width: 0.5, color: theme.c.glassRim })
        .shadow({ radius: 16, color: theme.c.glassShadow, offsetY: 4 })
        .constraintSize({ maxWidth: '90%' })
        .transition(TransitionEffect.translate({ y: -60 }).combine(TransitionEffect.OPACITY).animation({ duration: 280 }))
        .onClick(() => app.dismissToast())
      }
    }
    .width('100%')
    .padding({ top: 8 })
    .alignItems(HorizontalAlign.Center)
    .hitTestBehavior(HitTestMode.Transparent)
  }
}

/** 应用锁：回到前台要先过生物识别或锁屏密码。 */
@ComponentV2
export struct LockView {
  @Local trying: boolean = false;

  aboutToAppear(): void {
    this.unlock();
  }

  private unlock(): void {
    if (this.trying) {
      return;
    }
    this.trying = true;
    authenticate(t('lock_prompt')).then((ok: boolean) => {
      this.trying = false;
      if (ok) {
        app.locked = false;
      }
    });
  }

  build() {
    Column({ space: 18 }) {
      Image($r('app.media.app_icon')).width(72).height(72).borderRadius(17)
      Icon({ d: Lucide.lock, fillD: Lucide.lockFill, iconSize: 22, color: theme.c.secondaryLabel })
      Text(t('lock_title')).fontSize(Type.title3).fontWeight(FontWeight.Medium).fontColor(theme.c.label)
      CapsuleButton({ label: t('lock_unlock'), kind: ButtonKind.FILLED, onTap: () => this.unlock() })
        .constraintSize({ maxWidth: 260 })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor(theme.c.groupedBackground)
    .onClick(() => {})
  }
}

/** 系统身份验证（面容 / 指纹，失败可用锁屏密码）。 */
export function authenticate(title: string): Promise<boolean> {
  return new Promise<boolean>((resolve) => {
    try {
      const challenge = new Uint8Array(16);
      for (let i = 0; i < 16; i++) {
        challenge[i] = Math.floor(Math.random() * 256);
      }
      const param: userAuth.AuthParam = {
        challenge: challenge,
        authType: [userAuth.UserAuthType.FACE, userAuth.UserAuthType.FINGERPRINT, userAuth.UserAuthType.PIN],
        authTrustLevel: userAuth.AuthTrustLevel.ATL1
      };
      const widget: userAuth.WidgetParam = { title: title };
      const inst = userAuth.getUserAuthInstance(param, widget);
      inst.on('result', {
        onResult: (r: userAuth.UserAuthResult) => {
          resolve(r.result === userAuth.UserAuthResultCode.SUCCESS);
        }
      });
      inst.start();
    } catch (e) {
      resolve(false);
    }
  });
}

/** 是否能做身份验证（没设锁屏密码时不能开应用锁）。 */
export function canAuthenticate(): boolean {
  try {
    userAuth.getAvailableStatus(userAuth.UserAuthType.PIN, userAuth.AuthTrustLevel.ATL1);
    return true;
  } catch (e) {
    return false;
  }
}

/** 内核版本（关于页用）。 */
export function coreVersionText(): string {
  return galaxy.coreVersion();
}

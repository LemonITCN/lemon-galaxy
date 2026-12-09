import { app } from '../../model/AppModel';
import { Route } from '../../model/Navigator';
import { theme, Type } from '../../theme/Theme';
import { t } from '../../core/I18n';
import { InlinePage } from '../../components/Bars';

/*
 * 还没做的路由页的占位（F1 建好路由时一次放齐）。各组做好自己的页面后，
 * 在 Routes.ets 的 RouteContent 里把对应一行换成真页面，并删掉这里对应的占位。
 */

/** 占位页：标题 + 返回 + 一行灰字。 */
@ComponentV2
export struct RoutePlaceholder {
  @Param @Require title: string;
  @Param showBack: boolean = true;
  @Param note: string = '';

  build() {
    InlinePage({
      title: this.title,
      showBack: this.showBack,
      onBack: () => { app.nav.back(); },
      content: () => { this.body(); }
    })
  }

  @Builder
  body() {
    Text(this.note)
      .fontSize(Type.footnote)
      .fontColor(theme.c.tertiaryLabel)
      .width('100%')
      .textAlign(TextAlign.Center)
      .padding({ top: 60, left: 24, right: 24 })
  }
}

import {
  ThumbLayout,
  ThumbHand
} from '../common/SettingsStore';
import {
  ThumbMetrics,
  Point,
  ZERO_INSETS,
  clampNum,
  rgba,
  whiteA,
  blackA,
  accentA,
  formatClock,
  arcPivot,
  arcButtonCenters,
  arcPathCmd,
  standardIds,
  douyinFractionTarget,
  douyinPrecisionTarget
} from './ThumbMath';

function pickTouch(event: TouchEvent): TouchObject | undefined {
  if (event.changedTouches && event.changedTouches.length > 0) {
    return event.changedTouches[0];
  }
  if (event.touches && event.touches.length > 0) {
    return event.touches[0];
  }
  return undefined;
}

function isDisabledKind(kind: string): boolean {
  return kind === 'next' || kind === 'prev';
}

/** 圆形拇指按钮，支持尺寸、透明度与主题色配置 */
@Component
struct ThumbButton {
  @Prop kind: string = 'play';
  @Prop emphasized: boolean = false;
  @Prop subtle: boolean = false;
  @Prop chromeOpacity: number = 0.55;
  @Prop followThemeColor: boolean = true;
  @Prop buttonScale: number = 1;
  @Prop skipSeconds: number = 10;
  onTap: () => void = () => {
  };

  private visualSize(): number {
    const base = this.subtle ? ThumbMetrics.arcButtonVisual : ThumbMetrics.buttonVisual;
    return base * clampNum(this.buttonScale, 0.7, 1.4);
  }

  private bgColor(): string {
    const c = this.chromeOpacity;
    if (this.emphasized) {
      if (this.followThemeColor) {
        return rgba(20, 51, 66, ThumbMetrics.alpha(c, this.subtle ? 0.32 : 0.46));
      }
      return rgba(36, 36, 36, ThumbMetrics.alpha(c, this.subtle ? 0.30 : 0.44));
    }
    return blackA(ThumbMetrics.alpha(c, this.subtle ? 0.20 : 0.34));
  }

  private fgColor(): string {
    const c = this.chromeOpacity;
    if (this.emphasized) {
      const a = ThumbMetrics.iconAlpha(c, this.subtle ? 0.86 : 0.94);
      return this.followThemeColor ? accentA(a) : whiteA(a);
    }
    if (isDisabledKind(this.kind)) {
      return whiteA(ThumbMetrics.iconAlpha(c, 0.45));
    }
    return whiteA(ThumbMetrics.iconAlpha(c, this.subtle ? 0.78 : 0.86));
  }

  private btnBorderColor(): string {
    const c = this.chromeOpacity;
    if (this.emphasized) {
      if (this.followThemeColor) {
        return accentA(ThumbMetrics.alpha(c, this.subtle ? 0.34 : 0.48));
      }
      return whiteA(ThumbMetrics.alpha(c, this.subtle ? 0.28 : 0.40));
    }
    const a = ThumbMetrics.alpha(c, isDisabledKind(this.kind) ? 0.06 : (this.subtle ? 0.15 : 0.18));
    return whiteA(a);
  }

  private glyphSize(): number {
    if (this.kind === 'play' || this.kind === 'pause') {
      return this.subtle ? 21 : 24;
    }
    return this.subtle ? 18 : 20;
  }

  build() {
    Stack() {
      Stack() {
        if (this.kind === 'play' || this.kind === 'pause') {
          Text(this.kind === 'pause' ? '⏸' : '▶')
            .fontSize(this.glyphSize())
            .fontColor(this.fgColor())
        } else if (this.kind === 'forward' || this.kind === 'back') {
          Stack() {
            Text('↻')
              .fontSize(this.subtle ? 24 : 26)
              .fontColor(this.fgColor())
              .scale({ x: this.kind === 'forward' ? -1 : 1, y: 1 })
            Text(this.kind === 'forward' ? `+${this.skipSeconds}` : `-${this.skipSeconds}`)
              .fontSize(this.subtle ? 8.5 : 9)
              .fontWeight(FontWeight.Bolder)
              .fontColor(this.fgColor())
          }
          .alignContent(Alignment.Center)
        } else if (this.kind === 'next') {
          Text('⏭')
            .fontSize(this.glyphSize())
            .fontColor(this.fgColor())
        } else if (this.kind === 'prev') {
          Text('⏮')
            .fontSize(this.glyphSize())
            .fontColor(this.fgColor())
        } else {
          Text('⋯')
            .fontSize(this.glyphSize() + 4)
            .fontColor(this.fgColor())
        }
      }
      .width(this.visualSize())
      .height(this.visualSize())
      .borderRadius(this.visualSize() / 2)
      .backgroundColor(this.bgColor())
      .border({ width: 1, color: this.btnBorderColor() })
      .alignContent(Alignment.Center)
    }
    .width(ThumbMetrics.button)
    .height(ThumbMetrics.button)
    .alignContent(Alignment.Center)
    .onClick(() => {
      if (!isDisabledKind(this.kind)) {
        this.onTap();
      }
    })
  }
}

/** 线性进度条（水平 / 垂直），支持点按与拖动 */
@Component
struct ThumbBar {
  @Prop durationMs: number = 0;
  @Prop positionMs: number = 0;
  @Prop compact: boolean = false;
  @Prop vertical: boolean = false;
  @Prop chromeOpacity: number = 0.55;
  @Prop followThemeColor: boolean = true;
  @State dragging: boolean = false;
  @State localMs: number = 0;
  @State extent: number = 0;
  onScrubStart: () => void = () => {
  };
  onScrub: (ms: number) => void = () => {
  };
  onScrubEnd: (ms: number) => void = () => {
  };

  private shownMs(): number {
    return this.dragging ? this.localMs : this.positionMs;
  }

  private fraction(): number {
    if (this.durationMs <= 0) {
      return 0;
    }
    return clampNum(this.shownMs() / this.durationMs, 0, 1);
  }

  private accentColor(): string {
    return this.followThemeColor ? '#4CC4FF' : '#FFFFFF';
  }

  private trackHeight(): number {
    return this.compact ? 36 : 44;
  }

  private at(local: number): number {
    if (this.durationMs <= 0 || this.extent <= 0) {
      return 0;
    }
    let f = clampNum(local / this.extent, 0, 1);
    if (this.vertical) {
      f = 1 - f;
    }
    return Math.round(this.durationMs * f);
  }

  private handleTouch(event: TouchEvent): void {
    const t = pickTouch(event);
    if (!t) {
      return;
    }
    const local = this.vertical ? t.y : t.x;
    if (event.type === TouchType.Down) {
      this.dragging = true;
      const ms = this.at(local);
      this.localMs = ms;
      this.onScrubStart();
      this.onScrub(ms);
    } else if (event.type === TouchType.Move) {
      if (!this.dragging) {
        return;
      }
      const ms = this.at(local);
      this.localMs = ms;
      this.onScrub(ms);
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      if (!this.dragging) {
        return;
      }
      const ms = this.localMs;
      this.dragging = false;
      this.onScrubEnd(ms);
    }
  }

  private knobAlpha(): number {
    return ThumbMetrics.alpha(this.chromeOpacity, 1);
  }

  private trackAlpha(): number {
    return ThumbMetrics.alpha(this.chromeOpacity, 0.28);
  }

  private verticalHeadY(): number {
    if (this.extent <= 24) {
      return 12;
    }
    const top = 12;
    const bottom = this.extent - 12;
    return bottom - (bottom - top) * this.fraction();
  }

  private horizontalHeadX(): number {
    if (this.extent <= 16) {
      return 8;
    }
    const left = 8;
    const right = this.extent - 8;
    return left + (right - left) * this.fraction();
  }

  @Builder
  VerticalTrack() {
    Stack() {
      if (this.extent > 24) {
        Column()
          .width(6)
          .height(this.extent - 24)
          .borderRadius(3)
          .backgroundColor(whiteA(this.trackAlpha()))
          .position({ x: 26 - 3, y: 12 })
        Column()
          .width(6)
          .height(Math.max(0, this.extent - 12 - this.verticalHeadY()))
          .borderRadius(3)
          .backgroundColor(this.accentColor())
          .opacity(this.knobAlpha())
          .position({ x: 26 - 3, y: this.verticalHeadY() })
        Column()
          .width(22)
          .height(22)
          .borderRadius(11)
          .backgroundColor(this.accentColor())
          .opacity(this.knobAlpha())
          .position({ x: 26 - 11, y: this.verticalHeadY() - 11 })
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Block)
    .onAreaChange((oldValue: Area, newValue: Area) => {
      const hh = Number(newValue.height);
      if (!isNaN(hh) && hh > 0) {
        this.extent = hh;
      }
    })
    .onTouch((event: TouchEvent) => {
      this.handleTouch(event);
    })
  }

  build() {
    Stack() {
      if (this.vertical) {
        this.VerticalTrack()
      } else {
        Column() {
          Row() {
            Text(formatClock(this.shownMs()))
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
          Text(formatClock(this.durationMs))
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
        }
        .width('100%')
        .height(16)
        .justifyContent(FlexAlign.SpaceBetween)

        Stack() {
          if (this.extent > 16) {
            Column()
              .width(this.extent - 16)
              .height(6)
              .borderRadius(3)
              .backgroundColor(whiteA(this.trackAlpha()))
              .position({ x: 8, y: this.trackHeight() / 2 - 3 })
            if (this.fraction() > 0) {
              Column()
                .width(Math.max(0, (this.extent - 16) * this.fraction()))
                .height(6)
                .borderRadius(3)
                .backgroundColor(this.accentColor())
                .opacity(this.knobAlpha())
                .position({ x: 8, y: this.trackHeight() / 2 - 3 })
            }
            Column()
              .width(22)
              .height(22)
              .borderRadius(11)
              .backgroundColor(this.accentColor())
              .opacity(this.knobAlpha())
              .position({ x: this.horizontalHeadX() - 11, y: this.trackHeight() / 2 - 11 })
          }
        }
        .width('100%')
        .height(this.trackHeight())
        .hitTestBehavior(HitTestMode.Block)
        .onAreaChange((oldValue: Area, newValue: Area) => {
          const ww = Number(newValue.width);
          if (!isNaN(ww) && ww > 0) {
            this.extent = ww;
          }
        })
          .onTouch((event: TouchEvent) => {
            this.handleTouch(event);
          })
        }
        .width('100%')
        .height('100%')
      }
    }
    .width('100%')
    .height('100%')
  }
}

/** ArkUI Path 的 commands 坐标单位为 px，而布局计算全部基于 vp，统一换算后再绘制 */
function arcPathCmdPx(cx: number, cy: number, r: number, start: number, sweep: number): string {
  return arcPathCmd(vp2px(cx), vp2px(cy), vp2px(r), start, sweep);
}

/** arc 布局的弧形参考线（两条四分之一圆弧，从底边朝拇指侧抬起） */
@Component
struct ArcGuide {
  @Prop right: boolean = true;
  @Prop pivotX: number = 0;
  @Prop pivotY: number = 0;
  @Prop innerRadius: number = 104;
  @Prop outerRadius: number = 172;
  @Prop guideColor: string = 'rgba(255,255,255,0.12)';
  @Prop canvasW: number = 0;
  @Prop canvasH: number = 0;

  private guideCmd(radius: number): string {
    const start = this.right ? Math.PI : 0;
    const sweep = this.right ? 86 * Math.PI / 180 : -86 * Math.PI / 180;
    return arcPathCmdPx(this.pivotX, this.pivotY, radius, start, sweep);
  }

  build() {
    Stack() {
      if (this.canvasW > 0 && this.canvasH > 0) {
        Path({ width: this.canvasW, height: this.canvasH, commands: this.guideCmd(this.innerRadius) })
          .fill('#00000000')
          .stroke(this.guideColor)
          .strokeWidth(1.2)
        Path({ width: this.canvasW, height: this.canvasH, commands: this.guideCmd(this.outerRadius) })
          .fill('#00000000')
          .stroke(this.guideColor)
          .strokeWidth(1.2)
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.None)
  }
}

/** arcTrack 布局：贴角四分之一圆弧进度条 */
@Component
struct ArcTrackScrubber {
  @Prop right: boolean = true;
  @Prop pivotX: number = 0;
  @Prop pivotY: number = 0;
  @Prop radius: number = 188;
  @Prop durationMs: number = 0;
  @Prop positionMs: number = 0;
  @Prop chromeOpacity: number = 0.55;
  @Prop followThemeColor: boolean = true;
  @Prop canvasW: number = 0;
  @Prop canvasH: number = 0;
  @State dragging: boolean = false;
  @State localMs: number = 0;
  onScrubStart: () => void = () => {
  };
  onScrub: (ms: number) => void = () => {
  };
  onScrubEnd: (ms: number) => void = () => {
  };

  private shownMs(): number {
    return this.dragging ? this.localMs : this.positionMs;
  }

  private fraction(): number {
    if (this.durationMs <= 0) {
      return 0;
    }
    return clampNum(this.shownMs() / this.durationMs, 0, 1);
  }

  private startAngle(): number {
    return this.right ? Math.PI : 0;
  }

  private fullSweep(): number {
    return this.right ? Math.PI / 2 : -Math.PI / 2;
  }

  private nearArc(x: number, y: number): boolean {
    const inward = this.right ? this.pivotX - x : x - this.pivotX;
    const up = this.pivotY - y;
    if (inward < -36 || up < -36) {
      return false;
    }
    const dist = Math.sqrt(inward * inward + up * up);
    return Math.abs(dist - this.radius) <= 36;
  }

  private at(x: number, y: number): number {
    const inward = this.right ? this.pivotX - x : x - this.pivotX;
    const up = this.pivotY - y;
    let angle = Math.atan2(Math.max(0, up), Math.max(0, inward));
    const maxAngle = Math.PI / 2;
    if (angle < 0) {
      angle = 0;
    }
    if (angle > maxAngle) {
      angle = maxAngle;
    }
    const f = angle / maxAngle;
    if (this.durationMs <= 0) {
      return 0;
    }
    return clampNum(Math.round(this.durationMs * f), 0, this.durationMs);
  }

  private handleTouch(event: TouchEvent): void {
    const t = pickTouch(event);
    if (!t) {
      return;
    }
    if (event.type === TouchType.Down) {
      if (!this.nearArc(t.x, t.y)) {
        return;
      }
      this.dragging = true;
      const ms = this.at(t.x, t.y);
      this.localMs = ms;
      this.onScrubStart();
      this.onScrub(ms);
    } else if (event.type === TouchType.Move) {
      if (!this.dragging) {
        return;
      }
      const ms = this.at(t.x, t.y);
      this.localMs = ms;
      this.onScrub(ms);
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      if (!this.dragging) {
        return;
      }
      const ms = this.localMs;
      this.dragging = false;
      this.onScrubEnd(ms);
    }
  }

  private trackCmd(): string {
    return arcPathCmdPx(this.pivotX, this.pivotY, this.radius, this.startAngle(), this.fullSweep());
  }

  private fillCmd(): string {
    const frac = this.fraction();
    return arcPathCmdPx(this.pivotX, this.pivotY, this.radius, this.startAngle(), this.fullSweep() * frac);
  }

  private accentWithOpacity(alpha: number): string {
    return this.followThemeColor ? accentA(alpha) : whiteA(alpha);
  }

  private headX(): number {
    const angle = this.startAngle() + this.fullSweep() * this.fraction();
    return this.pivotX + Math.cos(angle) * this.radius;
  }

  private headY(): number {
    const angle = this.startAngle() + this.fullSweep() * this.fraction();
    return this.pivotY + Math.sin(angle) * this.radius;
  }

  build() {
    Stack() {
      if (this.canvasW > 0 && this.canvasH > 0) {
        Path({ width: this.canvasW, height: this.canvasH, commands: this.trackCmd() })
          .fill('#00000000')
          .stroke(whiteA(ThumbMetrics.alpha(this.chromeOpacity, 0.22)))
          .strokeWidth(5.5)
          .strokeLineCap(LineCapStyle.Round)
        if (this.fraction() > 0) {
          Path({ width: this.canvasW, height: this.canvasH, commands: this.fillCmd() })
            .fill('#00000000')
            .stroke(this.accentWithOpacity(ThumbMetrics.alpha(this.chromeOpacity, 0.85)))
            .strokeWidth(5.5)
            .strokeLineCap(LineCapStyle.Round)
        }
        Circle({ width: 19, height: 19 })
          .fill(this.accentWithOpacity(ThumbMetrics.alpha(this.chromeOpacity, 0.85)))
          .position({ x: this.headX() - 9.5, y: this.headY() - 9.5 })
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Block)
    .onTouch((event: TouchEvent) => {
      this.handleTouch(event);
    })
  }
}

/** 抖音式进度条：贴底细线，按住变粗，上移进入精密模式 */
@Component
struct DouyinBar {
  @Prop containerW: number = 0;
  @Prop containerH: number = 0;
  @Prop barLeft: number = 8;
  @Prop barWidth: number = 0;
  @Prop durationMs: number = 0;
  @Prop positionMs: number = 0;
  @Prop chromeOpacity: number = 0.55;
  @Prop followThemeColor: boolean = true;
  @Prop precisionEnabled: boolean = true;
  @Prop hidePreview: boolean = false;
  @State engaged: boolean = false;
  @State precision: boolean = false;
  @State localMs: number = 0;
  onEngagedChange: (engaged: boolean) => void = () => {
  };
  onScrubStart: () => void = () => {
  };
  onScrub: (ms: number) => void = () => {
  };
  onScrubEnd: (ms: number) => void = () => {
  };
  private anchorX: number = 0;
  private anchorTime: number = 0;
  private downY: number = 0;

  private shownMs(): number {
    return this.engaged ? this.localMs : this.positionMs;
  }

  private fraction(): number {
    if (this.durationMs <= 0) {
      return 0;
    }
    return clampNum(this.shownMs() / this.durationMs, 0, 1);
  }

  private accentColor(): string {
    return this.followThemeColor ? '#4CC4FF' : '#FFFFFF';
  }

  private playedAlpha(): number {
    return this.engaged ? 1 : ThumbMetrics.alpha(this.chromeOpacity, 0.92);
  }

  private trackAlpha(): number {
    return this.engaged ? 0.38 : ThumbMetrics.alpha(this.chromeOpacity, 0.28);
  }

  private trackHeight(): number {
    return this.engaged ? 14 : 3;
  }

  private playedWidth(): number {
    const w = this.barWidth * this.fraction();
    if (w <= 0) {
      return 0;
    }
    return Math.max(w, this.trackHeight());
  }

  private knobX(): number {
    const x = this.barWidth * this.fraction();
    return clampNum(x, 11, Math.max(11, this.barWidth - 11));
  }

  private handleTouch(event: TouchEvent): void {
    const t = pickTouch(event);
    if (!t) {
      return;
    }
    if (event.type === TouchType.Down) {
      const target = douyinFractionTarget(t.x / Math.max(1, this.barWidth), this.durationMs);
      this.engaged = true;
      this.precision = false;
      this.localMs = target;
      this.downY = t.y;
      this.anchorX = t.x;
      this.anchorTime = target;
      this.onEngagedChange(true);
      this.onScrubStart();
      this.onScrub(target);
    } else if (event.type === TouchType.Move) {
      if (!this.engaged) {
        return;
      }
      const lifted = this.downY - t.y;
      let prec = this.precision;
      if (!prec && this.precisionEnabled && lifted >= 40) {
        prec = true;
        this.anchorX = t.x;
        this.anchorTime = this.localMs;
      }
      let target = 0;
      if (prec) {
        target = douyinPrecisionTarget(this.anchorTime, t.x - this.anchorX, this.barWidth, this.durationMs);
      } else {
        target = douyinFractionTarget(t.x / Math.max(1, this.barWidth), this.durationMs);
        this.anchorX = t.x;
        this.anchorTime = target;
      }
      this.precision = prec;
      this.localMs = target;
      this.onScrub(target);
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      if (!this.engaged) {
        return;
      }
      const target = this.localMs;
      this.engaged = false;
      this.precision = false;
      this.onScrubEnd(target);
      this.onEngagedChange(false);
    }
  }

  @Builder
  BarArea() {
    Stack() {
      // 轨道
      Column()
        .width(this.barWidth)
        .height(this.trackHeight())
        .borderRadius(this.trackHeight() / 2)
        .backgroundColor(whiteA(this.trackAlpha()))
        .position({ x: 0, y: 48 - 6 - this.trackHeight() })
      if (this.playedWidth() > 0) {
        Column()
          .width(Math.max(this.playedWidth(), this.trackHeight()))
          .height(this.trackHeight())
          .borderRadius(this.trackHeight() / 2)
          .backgroundColor(this.accentColor())
          .opacity(this.playedAlpha())
          .position({ x: 0, y: 48 - 6 - this.trackHeight() })
      }
      if (this.engaged) {
        Column()
          .width(24)
          .height(24)
          .borderRadius(12)
          .backgroundColor('rgba(0,0,0,0.4)')
          .position({ x: this.knobX() - 12, y: 48 - 6 - this.trackHeight() / 2 - 12 })
        Column()
          .width(22)
          .height(22)
          .borderRadius(11)
          .backgroundColor(this.accentColor())
          .position({ x: this.knobX() - 11, y: 48 - 6 - this.trackHeight() / 2 - 11 })
      }
    }
    .width(this.barWidth)
    .height(48)
    .position({ x: this.barLeft, y: this.containerH - 48 })
    .hitTestBehavior(HitTestMode.Block)
    .onTouch((event: TouchEvent) => {
      this.handleTouch(event);
    })
  }

  @Builder
  Preview() {
    Column() {
      Row() {
        Text(formatClock(this.shownMs()))
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
        Text(' / ')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor('rgba(255,255,255,0.7)')
        Text(formatClock(this.durationMs))
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor('rgba(255,255,255,0.7)')
      }
      if (this.precision) {
        Text('精密')
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor('#8BE9A8')
          .margin({ top: 2 })
      }
    }
    .width(this.containerW - 48)
    .alignItems(HorizontalAlign.Center)
    .position({ x: 24, y: this.containerH - 48 - 4 - 56 })
    .hitTestBehavior(HitTestMode.None)
  }

  build() {
    Stack() {
      this.BarArea()
      if (this.engaged && !this.hidePreview) {
        this.Preview()
      }
    }
    .width(this.containerW)
    .height(this.containerH)
    .hitTestBehavior(HitTestMode.None)
  }
}

/** 横屏拇指控件总成：根据布局渲染对应控件，手势在播放页统一处理 */
@Component
export struct ThumbControls {
  @Prop layout: string = ThumbLayout.OFF;
  @Prop hand: string = ThumbHand.RIGHT;
  @Prop skipSeconds: number = 10;
  @Prop barWidthDp: number = 240;
  @Prop chromeOpacity: number = 0.55;
  @Prop followThemeColor: boolean = true;
  @Prop precisionMode: boolean = true;
  @Prop buttonScale: number = 1;
  @Prop hideScrubPreview: boolean = false;
  @Prop @Watch('onFloatingSettingChange') floatingLeft: number = -1;
  @Prop @Watch('onFloatingSettingChange') floatingTop: number = -1;
  @Prop playing: boolean = false;
  @Prop positionMs: number = 0;
  @Prop durationMs: number = 0;
  @State w: number = 0;
  @State h: number = 0;
  @State floatingPxX: number = -1;
  @State floatingPxY: number = -1;
  @State douyinEngaged: boolean = false;
  private floatDragStartX: number = 0;
  private floatDragStartY: number = 0;
  private floatDragBaseX: number = 0;
  private floatDragBaseY: number = 0;
  private floatDragging: boolean = false;
  onPlayPause: () => void = () => {
  };
  onSkipBack: () => void = () => {
  };
  onSkipForward: () => void = () => {
  };
  onMore: () => void = () => {
  };
  onScrubStart: () => void = () => {
  };
  onScrub: (ms: number) => void = () => {
  };
  onScrubEnd: (ms: number) => void = () => {
  };
  onFloatingMoved: (left: number, top: number) => void = () => {
  };

  onFloatingSettingChange(): void {
    this.floatingPxX = -1;
    this.floatingPxY = -1;
  }

  private rightHand(): boolean {
    return this.hand === ThumbHand.RIGHT;
  }

  private side(): number {
    return ThumbMetrics.sideInset(this.rightHand(), ZERO_INSETS);
  }

  private bottom(): number {
    return ThumbMetrics.bottomInset(ZERO_INSETS);
  }

  private barWidth(): number {
    const side = this.side();
    const available = Math.max(180, this.w - side - 24);
    return Math.min(this.barWidthDp > 0 ? this.barWidthDp : 240, available);
  }

  private barHeightCompact(): number {
    return 52;
  }

  private barHeightNormal(): number {
    return 60;
  }

  private buttonKey(id: string): string {
    return `${id}_${this.playing ? 1 : 0}_${this.skipSeconds}_${this.chromeOpacity}_${this.followThemeColor ? 1 : 0}_${this.buttonScale}_${Math.round(this.w)}x${Math.round(this.h)}`;
  }

  private kindOf(id: string): string {
    if (id === 'play') {
      return this.playing ? 'pause' : 'play';
    }
    return id;
  }

  private tap(id: string): void {
    if (id === 'play') {
      this.onPlayPause();
    } else if (id === 'forward') {
      this.onSkipForward();
    } else if (id === 'back') {
      this.onSkipBack();
    } else if (id === 'more') {
      this.onMore();
    }
  }

  private anchorIsCompact(): boolean {
    return this.layout === ThumbLayout.GESTURES || this.layout === ThumbLayout.ZONES;
  }

  // ---------- corner / gestures / halfBar / zones ----------

  @Builder
  ButtonAt(id: string, x: number, y: number, emphasized: boolean, subtle: boolean) {
    ThumbButton({
      kind: this.kindOf(id),
      emphasized: emphasized,
      subtle: subtle,
      chromeOpacity: this.chromeOpacity,
      followThemeColor: this.followThemeColor,
      buttonScale: this.buttonScale,
      skipSeconds: this.skipSeconds,
      onTap: () => {
        this.tap(id);
      }
    })
      .position({ x: x, y: y })
  }

  @Builder
  AnchoredCluster() {
    // 按钮行
    ForEach(standardIds(this.rightHand(), true), (id: string, index: number) => {
      this.ButtonAt(id, this.clusterX0() + index * ThumbMetrics.step + 3, this.clusterY0(), id === 'play', false)
    }, (id: string) => this.buttonKey(id))
    // 进度条
    ThumbBar({
      durationMs: this.durationMs,
      positionMs: this.positionMs,
      compact: this.anchorIsCompact(),
      vertical: false,
      chromeOpacity: this.chromeOpacity,
      followThemeColor: this.followThemeColor,
      onScrubStart: () => {
        this.onScrubStart();
      },
      onScrub: (ms: number) => {
        this.onScrub(ms);
      },
      onScrubEnd: (ms: number) => {
        this.onScrubEnd(ms);
      }
    })
      .width(this.barWidth())
      .height(this.anchorIsCompact() ? this.barHeightCompact() : this.barHeightNormal())
      .position({
        x: this.clusterBarX(),
        y: this.clusterY0() - 8 - (this.anchorIsCompact() ? this.barHeightCompact() : this.barHeightNormal())
      })
  }

  private clusterRowW(): number {
    return ThumbMetrics.rowWidth6;
  }

  private clusterX0(): number {
    const side = this.side();
    return this.rightHand() ? this.w - side - this.clusterRowW() : side;
  }

  private clusterBarX(): number {
    const side = this.side();
    const bw = this.barWidth();
    return this.rightHand() ? this.w - side - bw : side;
  }

  private clusterY0(): number {
    return this.h - this.bottom() - ThumbMetrics.button;
  }

  // ---------- bottomCenter ----------

  @Builder
  BottomCenterLayout() {
    ForEach(standardIds(true, false), (id: string, index: number) => {
      this.ButtonAt(id, this.bottomCenterX0() + index * ThumbMetrics.step + 3, this.clusterY0(), id === 'play', false)
    }, (id: string) => this.buttonKey(id))
    ThumbBar({
      durationMs: this.durationMs,
      positionMs: this.positionMs,
      compact: false,
      vertical: false,
      chromeOpacity: this.chromeOpacity,
      followThemeColor: this.followThemeColor,
      onScrubStart: () => {
        this.onScrubStart();
      },
      onScrub: (ms: number) => {
        this.onScrub(ms);
      },
      onScrubEnd: (ms: number) => {
        this.onScrubEnd(ms);
      }
    })
      .width(this.w - 32)
      .height(this.barHeightNormal())
      .position({ x: 16, y: this.clusterY0() - 8 - this.barHeightNormal() })
  }

  private bottomCenterX0(): number {
    return (this.w - this.clusterRowW()) / 2;
  }

  // ---------- edgeRail ----------

  private edgeRailTop(): number {
    return Math.max(0, 8) + 56;
  }

  private edgeRailScale(): number {
    const top = Math.max(0, 8) + 56;
    const availH = this.h - top - this.bottom();
    return Math.min(1, Math.max(0.4, availH / 342));
  }

  private edgeRailX(): number {
    const scale = this.edgeRailScale();
    const cw = 112 * scale;
    const side = this.side();
    return this.rightHand() ? this.w - side - cw : side;
  }

  private edgeRailY(): number {
    const scale = this.edgeRailScale();
    const ch = 342 * scale;
    return this.h - this.bottom() - ch;
  }

  private edgeRailButtonIds(): string[] {
    const out: string[] = [];
    for (let i = standardIds(true, false).length - 1; i >= 0; i--) {
      out.push(standardIds(true, false)[i]);
    }
    return out;
  }

  @Builder
  EdgeRailLayout() {
    Stack() {
      if (this.rightHand()) {
        ThumbBar({
          durationMs: this.durationMs,
          positionMs: this.positionMs,
          compact: false,
          vertical: true,
          chromeOpacity: this.chromeOpacity,
          followThemeColor: this.followThemeColor,
          onScrubStart: () => {
            this.onScrubStart();
          },
          onScrub: (ms: number) => {
            this.onScrub(ms);
          },
          onScrubEnd: (ms: number) => {
            this.onScrubEnd(ms);
          }
        })
          .width(52)
          .height(342)
          .position({ x: 0, y: 0 })
        ForEach(this.edgeRailButtonIds(), (id: string, index: number) => {
          this.ButtonAt(id, 60, index * ThumbMetrics.step, id === 'play', false)
        }, (id: string) => this.buttonKey(id))
      } else {
        ForEach(this.edgeRailButtonIds(), (id: string, index: number) => {
          this.ButtonAt(id, 0, index * ThumbMetrics.step, id === 'play', false)
        }, (id: string) => this.buttonKey(id))
        ThumbBar({
          durationMs: this.durationMs,
          positionMs: this.positionMs,
          compact: false,
          vertical: true,
          chromeOpacity: this.chromeOpacity,
          followThemeColor: this.followThemeColor,
          onScrubStart: () => {
            this.onScrubStart();
          },
          onScrub: (ms: number) => {
            this.onScrub(ms);
          },
          onScrubEnd: (ms: number) => {
            this.onScrubEnd(ms);
          }
        })
          .width(52)
          .height(342)
          .position({ x: 60, y: 0 })
      }
    }
    .width(112)
    .height(342)
    .position({ x: this.edgeRailX(), y: this.edgeRailY() })
    .scale({
      x: this.edgeRailScale(),
      y: this.edgeRailScale(),
      centerX: 0,
      centerY: 0
    })
  }

  // ---------- floating ----------

  private floatingDefaultLeft(): number {
    const side = this.side();
    return this.rightHand() ? this.w - 400 - side : side;
  }

  private floatingDefaultTop(): number {
    return this.h - 130 - this.bottom();
  }

  private floatingLeftPx(): number {
    const raw = this.floatingPxX >= 0 ? this.floatingPxX
      : (this.floatingLeft >= 0 ? this.floatingLeft * this.w : this.floatingDefaultLeft());
    return clampNum(raw, 8, Math.max(8, this.w - 80));
  }

  private floatingTopPx(): number {
    const raw = this.floatingPxY >= 0 ? this.floatingPxY
      : (this.floatingTop >= 0 ? this.floatingTop * this.h : this.floatingDefaultTop());
    return clampNum(raw, 8, Math.max(8, this.h - 80));
  }

  private onHandleDown(t: TouchObject): void {
    this.floatDragging = true;
    this.floatDragStartX = t.windowX;
    this.floatDragStartY = t.windowY;
    this.floatDragBaseX = this.floatingLeftPx();
    this.floatDragBaseY = this.floatingTopPx();
  }

  private onHandleMove(t: TouchObject): void {
    if (!this.floatDragging) {
      return;
    }
    const nx = clampNum(this.floatDragBaseX + (t.windowX - this.floatDragStartX), 8, Math.max(8, this.w - 80));
    const ny = clampNum(this.floatDragBaseY + (t.windowY - this.floatDragStartY), 8, Math.max(8, this.h - 80));
    this.floatingPxX = nx;
    this.floatingPxY = ny;
  }

  private onHandleUp(): void {
    if (!this.floatDragging) {
      return;
    }
    this.floatDragging = false;
    if (this.floatingPxX >= 0 && this.floatingPxY >= 0 && this.w > 0 && this.h > 0) {
      this.onFloatingMoved(clampNum(this.floatingPxX / this.w, 0, 1), clampNum(this.floatingPxY / this.h, 0, 1));
    }
  }

  @Builder
  FloatingHandle() {
    Stack() {
      Text('⋮')
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor(whiteA(ThumbMetrics.iconAlpha(this.chromeOpacity, 0.78)))
    }
    .width(ThumbMetrics.buttonVisual)
    .height(ThumbMetrics.buttonVisual)
    .borderRadius(ThumbMetrics.buttonVisual / 2)
    .backgroundColor(whiteA(ThumbMetrics.alpha(this.chromeOpacity, 0.14)))
    .border({ width: 1, color: whiteA(ThumbMetrics.alpha(this.chromeOpacity, 0.22)) })
    .margin({ left: 3, right: 3 })
    .alignContent(Alignment.Center)
    .onTouch((event: TouchEvent) => {
      const t = pickTouch(event);
      if (!t) {
        return;
      }
      if (event.type === TouchType.Down) {
        this.onHandleDown(t);
      } else if (event.type === TouchType.Move) {
        this.onHandleMove(t);
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.onHandleUp();
      }
    })
  }

  @Builder
  FloatingPanel() {
    Stack() {
      Column() {
        ThumbBar({
          durationMs: this.durationMs,
          positionMs: this.positionMs,
          compact: true,
          vertical: false,
          chromeOpacity: this.chromeOpacity,
          followThemeColor: this.followThemeColor,
          onScrubStart: () => {
            this.onScrubStart();
          },
          onScrub: (ms: number) => {
            this.onScrub(ms);
          },
          onScrubEnd: (ms: number) => {
            this.onScrubEnd(ms);
          }
        })
          .width(this.barWidth())
          .height(this.barHeightCompact())
        Row() {
          if (this.rightHand()) {
            ForEach(standardIds(true, true), (id: string) => {
              ThumbButton({
                kind: this.kindOf(id),
                emphasized: id === 'play',
                subtle: false,
                chromeOpacity: this.chromeOpacity,
                followThemeColor: this.followThemeColor,
                buttonScale: this.buttonScale,
                skipSeconds: this.skipSeconds,
                onTap: () => {
                  this.tap(id);
                }
              })
                .margin({ left: 3, right: 3 })
            }, (id: string) => this.buttonKey(id))
            this.FloatingHandle()
          } else {
            this.FloatingHandle()
            ForEach(standardIds(false, true), (id: string) => {
              ThumbButton({
                kind: this.kindOf(id),
                emphasized: id === 'play',
                subtle: false,
                chromeOpacity: this.chromeOpacity,
                followThemeColor: this.followThemeColor,
                buttonScale: this.buttonScale,
                skipSeconds: this.skipSeconds,
                onTap: () => {
                  this.tap(id);
                }
              })
                .margin({ left: 3, right: 3 })
            }, (id: string) => this.buttonKey(id))
          }
        }
        .margin({ top: 8 })
        .alignItems(VerticalAlign.Center)
      }
      .width(400)
      .alignItems(this.rightHand() ? HorizontalAlign.End : HorizontalAlign.Start)
    }
    .width(400)
    .position({ x: this.floatingLeftPx(), y: this.floatingTopPx() })
  }

  // ---------- arc / arcTrack ----------

  private arcPlacesFor(layout: string): Point[] {
    return arcButtonCenters(layout, this.rightHand(), this.w, this.h, ZERO_INSETS);
  }

  private arcKindAt(index: number): string {
    return this.kindOf(standardIds(true, false)[index]);
  }

  private arcEmphasized(index: number): boolean {
    return standardIds(true, false)[index] === 'play';
  }

  private tapArc(index: number): void {
    this.tap(standardIds(true, false)[index]);
  }

  private arcPlaceKey(layout: string, index: number): string {
    const id = standardIds(true, false)[index];
    return `${layout}_${id}_${this.playing ? 1 : 0}_${this.skipSeconds}_${this.chromeOpacity}_${this.followThemeColor ? 1 : 0}_${this.buttonScale}_${Math.round(this.w)}x${Math.round(this.h)}`;
  }

  @Builder
  ArcLayout() {
    ArcGuide({
      right: this.rightHand(),
      pivotX: this.arcPivotX(ThumbLayout.ARC),
      pivotY: this.arcPivotY(ThumbLayout.ARC),
      innerRadius: 104,
      outerRadius: 172,
      guideColor: whiteA(ThumbMetrics.alpha(this.chromeOpacity, 0.12)),
      canvasW: this.w,
      canvasH: this.h
    })
      .width('100%')
      .height('100%')
    ForEach(this.arcPlacesFor(ThumbLayout.ARC), (p: Point, index: number) => {
      ThumbButton({
        kind: this.arcKindAt(index),
        emphasized: this.arcEmphasized(index),
        subtle: true,
        chromeOpacity: this.chromeOpacity,
        followThemeColor: this.followThemeColor,
        buttonScale: this.buttonScale,
        skipSeconds: this.skipSeconds,
        onTap: () => {
          this.tapArc(index);
        }
      })
        .position({ x: p.x - ThumbMetrics.button / 2, y: p.y - ThumbMetrics.button / 2 })
    }, (p: Point, index: number) => this.arcPlaceKey(ThumbLayout.ARC, index))
    ThumbBar({
      durationMs: this.durationMs,
      positionMs: this.positionMs,
      compact: true,
      vertical: false,
      chromeOpacity: this.chromeOpacity,
      followThemeColor: this.followThemeColor,
      onScrubStart: () => {
        this.onScrubStart();
      },
      onScrub: (ms: number) => {
        this.onScrub(ms);
      },
      onScrubEnd: (ms: number) => {
        this.onScrubEnd(ms);
      }
    })
      .width(this.barWidth())
      .height(this.barHeightCompact())
      .position({ x: this.arcBarX(), y: this.h - this.bottom() - this.barHeightCompact() })
  }

  private arcPivotX(layout: string): number {
    return arcPivot(layout, this.rightHand(), this.w, this.h, ZERO_INSETS).x;
  }

  private arcPivotY(layout: string): number {
    return arcPivot(layout, this.rightHand(), this.w, this.h, ZERO_INSETS).y;
  }

  private arcBarX(): number {
    const side = this.side();
    const bw = this.barWidth();
    return this.rightHand() ? this.w - side - 200 - bw : side + 200;
  }

  @Builder
  ArcTrackLayout() {
    ArcTrackScrubber({
      right: this.rightHand(),
      pivotX: this.arcPivotX(ThumbLayout.ARC_TRACK),
      pivotY: this.arcPivotY(ThumbLayout.ARC_TRACK),
      radius: 188,
      durationMs: this.durationMs,
      positionMs: this.positionMs,
      chromeOpacity: this.chromeOpacity,
      followThemeColor: this.followThemeColor,
      canvasW: this.w,
      canvasH: this.h,
      onScrubStart: () => {
        this.onScrubStart();
      },
      onScrub: (ms: number) => {
        this.onScrub(ms);
      },
      onScrubEnd: (ms: number) => {
        this.onScrubEnd(ms);
      }
    })
      .width('100%')
      .height('100%')
    ForEach(this.arcPlacesFor(ThumbLayout.ARC_TRACK), (p: Point, index: number) => {
      ThumbButton({
        kind: this.arcKindAt(index),
        emphasized: this.arcEmphasized(index),
        subtle: true,
        chromeOpacity: this.chromeOpacity,
        followThemeColor: this.followThemeColor,
        buttonScale: this.buttonScale,
        skipSeconds: this.skipSeconds,
        onTap: () => {
          this.tapArc(index);
        }
      })
        .position({ x: p.x - ThumbMetrics.button / 2, y: p.y - ThumbMetrics.button / 2 })
    }, (p: Point, index: number) => this.arcPlaceKey(ThumbLayout.ARC_TRACK, index))
  }

  // ---------- zones ----------

  @Builder
  ZoneShades() {
    Row() {
      Column() {
        Text(`双击 −${this.skipSeconds} 秒`)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
      }
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 18 })
      .layoutWeight(1)
      .linearGradient({
        angle: 90,
        colors: [[whiteA(ThumbMetrics.alpha(this.chromeOpacity, 0.16)), 0], ['rgba(255,255,255,0)', 1]]
      })
      Column() {
        Text(`双击 +${this.skipSeconds} 秒`)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
      }
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.End)
      .padding({ right: 18 })
      .layoutWeight(1)
      .linearGradient({
        angle: 270,
        colors: [[whiteA(ThumbMetrics.alpha(this.chromeOpacity, 0.16)), 0], ['rgba(255,255,255,0)', 1]]
      })
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.None)
  }

  // ---------- douyin ----------

  @Builder
  DouyinLayout() {
    DouyinBar({
      containerW: this.w,
      containerH: this.h,
      barLeft: 8,
      barWidth: Math.max(0, this.w - 16),
      durationMs: this.durationMs,
      positionMs: this.positionMs,
      chromeOpacity: this.chromeOpacity,
      followThemeColor: this.followThemeColor,
      precisionEnabled: this.precisionMode,
      hidePreview: this.hideScrubPreview,
      onEngagedChange: (engaged: boolean) => {
        this.douyinEngaged = engaged;
      },
      onScrubStart: () => {
        this.onScrubStart();
      },
      onScrub: (ms: number) => {
        this.onScrub(ms);
      },
      onScrubEnd: (ms: number) => {
        this.onScrubEnd(ms);
      }
    })
    if (!this.douyinEngaged) {
      ForEach(standardIds(this.rightHand(), true), (id: string, index: number) => {
        this.ButtonAt(id, this.douyinX0() + index * ThumbMetrics.step + 3, this.douyinY0(), id === 'play', false)
      }, (id: string) => this.buttonKey(id))
    }
  }

  private douyinX0(): number {
    const side = this.side();
    return this.rightHand() ? this.w - side - ThumbMetrics.rowWidth6 : side;
  }

  private douyinY0(): number {
    return this.h - this.bottom() - 16 - ThumbMetrics.button;
  }

  build() {
    Stack() {
      if (this.w > 0 && this.h > 0 && this.layout !== ThumbLayout.OFF) {
        if (this.layout === ThumbLayout.CORNER || this.layout === ThumbLayout.GESTURES
          || this.layout === ThumbLayout.HALF_BAR || this.layout === ThumbLayout.ZONES) {
          if (this.layout === ThumbLayout.ZONES) {
            this.ZoneShades()
          }
          this.AnchoredCluster()
        } else if (this.layout === ThumbLayout.BOTTOM_CENTER) {
          this.BottomCenterLayout()
        } else if (this.layout === ThumbLayout.EDGE_RAIL) {
          this.EdgeRailLayout()
        } else if (this.layout === ThumbLayout.FLOATING) {
          this.FloatingPanel()
        } else if (this.layout === ThumbLayout.ARC) {
          this.ArcLayout()
        } else if (this.layout === ThumbLayout.ARC_TRACK) {
          this.ArcTrackLayout()
        } else if (this.layout === ThumbLayout.DOUYIN) {
          this.DouyinLayout()
        }
      }
    }
    .width('100%')
    .height('100%')
    .onAreaChange((oldValue: Area, newValue: Area) => {
      const ww = Number(newValue.width);
      const hh = Number(newValue.height);
      if (!isNaN(ww) && !isNaN(hh) && ww > 0 && hh > 0) {
        this.w = ww;
        this.h = hh;
      }
    })
  }
}

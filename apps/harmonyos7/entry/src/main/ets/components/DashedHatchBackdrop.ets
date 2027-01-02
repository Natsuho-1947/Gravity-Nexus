/**
 * 样式 A：45° 斜向虚线底纹填充组件（用于「已暂停」项目路线条、项目卡片与挂靠日程）。
 * Style A: 45-degree diagonal dashed hatch backdrop rendered statically via Canvas.
 * 纯静态一次性绘制，无动画无轮询，HitTestMode.None 不拦截下层点击事件。
 */
@Component
export struct DashedHatchBackdrop {
  @Prop @Watch('redraw') hatchColor: string = '#86868B';
  @Prop borderRadiusValue: number = 10;
  @Prop lineGap: number = 11;
  @Prop dashLength: number = 5.5;
  @Prop dashSpace: number = 3.5;
  @Prop lineWidth: number = 1.4;
  @Prop bgAlpha: number = 0.06;
  @Prop strokeAlpha: number = 0.36;

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private canvasW: number = 0;
  private canvasH: number = 0;

  private hexToRgba(hex: string, alpha: number): string {
    let clean: string = hex.trim();
    if (clean.startsWith('#')) {
      clean = clean.substring(1);
    }
    if (clean.length === 8) {
      clean = clean.substring(2);
    }
    if (clean.length !== 6) {
      return 'rgba(134, 134, 139, ' + alpha.toFixed(3) + ')';
    }
    const r: number = parseInt(clean.substring(0, 2), 16);
    const g: number = parseInt(clean.substring(2, 4), 16);
    const b: number = parseInt(clean.substring(4, 6), 16);
    if (isNaN(r) || isNaN(g) || isNaN(b)) {
      return 'rgba(134, 134, 139, ' + alpha.toFixed(3) + ')';
    }
    return 'rgba(' + r + ', ' + g + ', ' + b + ', ' + alpha.toFixed(3) + ')';
  }

  private redraw(): void {
    const w: number = this.canvasW;
    const h: number = this.canvasH;
    if (w <= 0 || h <= 0) {
      return;
    }
    const ctx: CanvasRenderingContext2D = this.ctx;
    ctx.clearRect(0, 0, w, h);

    ctx.fillStyle = this.hexToRgba(this.hatchColor, this.bgAlpha);
    ctx.fillRect(0, 0, w, h);

    ctx.save();
    ctx.strokeStyle = this.hexToRgba(this.hatchColor, this.strokeAlpha);
    ctx.lineWidth = this.lineWidth;
    ctx.lineCap = 'round';
    ctx.setLineDash([this.dashLength, this.dashSpace]);

    const step: number = Math.max(6, this.lineGap);
    ctx.beginPath();
    // 45° 斜向平行虚线：从左下到右上扫过整个矩形
    for (let x = -h; x <= w + h; x += step) {
      ctx.moveTo(x, 0);
      ctx.lineTo(x + h, h);
    }
    ctx.stroke();
    ctx.restore();
  }

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height('100%')
      .borderRadius(this.borderRadiusValue)
      .clip(true)
      .hitTestBehavior(HitTestMode.None)
      .onReady(() => {
        this.canvasW = this.ctx.width;
        this.canvasH = this.ctx.height;
        this.redraw();
      })
      .onAreaChange((_oldArea: Area, newArea: Area) => {
        const nw: number = Number(newArea.width);
        const nh: number = Number(newArea.height);
        if (nw > 0 && nh > 0 && (Math.abs(nw - this.canvasW) > 0.5 || Math.abs(nh - this.canvasH) > 0.5)) {
          this.canvasW = nw;
          this.canvasH = nh;
          this.redraw();
        }
      })
  }
}

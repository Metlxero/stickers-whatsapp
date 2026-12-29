package io.github.metlxero.stickers;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.RectF;
import android.view.MotionEvent;
import android.view.View;

/** Muestra la imagen y deja recortarla arrastrando los bordes, las esquinas o el centro. */
final class RecorteView extends View {
    private static final float MINIMO = 0.1f;
    private Bitmap imagen;
    private final RectF recorte = new RectF(0, 0, 1, 1);
    private final RectF marco = new RectF();
    private final Paint pincel = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
    private boolean izq, arr, der, aba, mover, sobreVideo;
    private float ultX, ultY;
    private final Medida medida;

    interface Medida { void es(RectF marco); }

    /** `medida` avisa del sitio que ocupa la imagen, para poner el video justo detrás. */
    RecorteView(Context c, Medida medida) {
        super(c);
        this.medida = medida;
        setContentDescription("Imagen del sticker. Arrastra los bordes para recortar");
    }

    void imagen(Bitmap b) { imagen = b; medir(); }
    /** Con el video detrás solo se dibuja el recorte. */
    void sobreVideo(boolean si) { sobreVideo = si; invalidate(); }
    RectF recorte() { return new RectF(recorte); }
    void todo() { recorte.set(0, 0, 1, 1); invalidate(); }

    void cuadrado() {
        if (imagen == null) return;
        float w = imagen.getWidth(), h = imagen.getHeight(), lado = Math.min(w, h);
        recorte.set((1 - lado / w) / 2, (1 - lado / h) / 2, (1 + lado / w) / 2, (1 + lado / h) / 2);
        invalidate();
    }

    private float x(float v) { return marco.left + v * marco.width(); }
    private float y(float v) { return marco.top + v * marco.height(); }

    @Override
    protected void onSizeChanged(int w, int h, int antesW, int antesH) { medir(); }

    private void medir() {
        if (imagen == null || getWidth() == 0) return;
        float m = Ui.dp(getContext(), 14);
        float e = Math.min((getWidth() - 2 * m) / imagen.getWidth(), (getHeight() - 2 * m) / imagen.getHeight());
        float w = imagen.getWidth() * e, h = imagen.getHeight() * e;
        marco.set((getWidth() - w) / 2, (getHeight() - h) / 2, (getWidth() + w) / 2, (getHeight() + h) / 2);
        medida.es(marco);
        invalidate();
    }

    @Override
    protected void onDraw(Canvas c) {
        if (imagen == null) return;
        if (!sobreVideo) c.drawBitmap(imagen, null, marco, pincel);
        float l = x(recorte.left), t = y(recorte.top), r = x(recorte.right), b = y(recorte.bottom);
        pincel.setStyle(Paint.Style.FILL);
        pincel.setColor(0xA6000000);
        c.drawRect(marco.left, marco.top, marco.right, t, pincel);
        c.drawRect(marco.left, b, marco.right, marco.bottom, pincel);
        c.drawRect(marco.left, t, l, b, pincel);
        c.drawRect(r, t, marco.right, b, pincel);
        pincel.setStyle(Paint.Style.STROKE);
        pincel.setStrokeWidth(Ui.dp(getContext(), 2));
        pincel.setColor(Ui.MORADO);
        c.drawRect(l, t, r, b, pincel);
        float cx = (l + r) / 2, cy = (t + b) / 2;
        float[][] puntos = {{l, t}, {cx, t}, {r, t}, {l, cy}, {r, cy}, {l, b}, {cx, b}, {r, b}};
        for (float[] p : puntos) {
            pincel.setStyle(Paint.Style.FILL);
            pincel.setColor(0xFFFFFFFF);
            c.drawCircle(p[0], p[1], Ui.dp(getContext(), 8), pincel);
            pincel.setColor(Ui.MORADO);
            c.drawCircle(p[0], p[1], Ui.dp(getContext(), 6), pincel);
        }
        pincel.setColor(0xFF000000);
    }

    @Override
    public boolean onTouchEvent(MotionEvent e) {
        if (imagen == null || !isEnabled()) return false;
        float px = e.getX(), py = e.getY();
        switch (e.getActionMasked()) {
            case MotionEvent.ACTION_DOWN: {
                float z = Ui.dp(getContext(), 28);
                float l = x(recorte.left), t = y(recorte.top), r = x(recorte.right), b = y(recorte.bottom);
                boolean enX = px > l - z && px < r + z, enY = py > t - z && py < b + z;
                if (!enX || !enY) return false;
                izq = Math.abs(px - l) < z && Math.abs(px - l) <= Math.abs(px - r);
                der = !izq && Math.abs(px - r) < z;
                arr = Math.abs(py - t) < z && Math.abs(py - t) <= Math.abs(py - b);
                aba = !arr && Math.abs(py - b) < z;
                mover = !(izq || der || arr || aba);
                getParent().requestDisallowInterceptTouchEvent(true);
                break;
            }
            case MotionEvent.ACTION_MOVE: {
                float dx = (px - ultX) / marco.width(), dy = (py - ultY) / marco.height();
                if (mover) {
                    dx = Math.max(-recorte.left, Math.min(1 - recorte.right, dx));
                    dy = Math.max(-recorte.top, Math.min(1 - recorte.bottom, dy));
                    recorte.offset(dx, dy);
                }
                float nx = (px - marco.left) / marco.width(), ny = (py - marco.top) / marco.height();
                if (izq) recorte.left = Math.max(0, Math.min(recorte.right - MINIMO, nx));
                if (der) recorte.right = Math.min(1, Math.max(recorte.left + MINIMO, nx));
                if (arr) recorte.top = Math.max(0, Math.min(recorte.bottom - MINIMO, ny));
                if (aba) recorte.bottom = Math.min(1, Math.max(recorte.top + MINIMO, ny));
                invalidate();
                break;
            }
            default:
                break;
        }
        ultX = px;
        ultY = py;
        return true;
    }
}

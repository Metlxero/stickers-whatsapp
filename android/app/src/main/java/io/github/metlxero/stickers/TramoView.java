package io.github.metlxero.stickers;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.view.MotionEvent;
import android.view.View;

/** Barra con dos tiradores para elegir el inicio y el final, de hasta 9,9 segundos. */
final class TramoView extends View {
    interface Cambio { void en(int inicio, int fin, boolean soltado); }

    private static final int MIN_MS = 500;
    private final Paint pincel = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Cambio cambio;
    private int total = 1, inicio, fin = 1, modo;
    private float desdeX;
    private int desdeInicio, desdeFin;

    TramoView(Context c, Cambio cambio) {
        super(c);
        this.cambio = cambio;
        setContentDescription("Fragmento. Arrastra los extremos para elegir el inicio y el final");
    }

    void total(int ms) {
        total = Math.max(1, ms);
        inicio = 0;
        fin = Math.min(total, Conversor.MAX_MS);
        invalidate();
        cambio.en(inicio, fin, true);
    }

    int inicio() { return inicio; }
    int fin() { return fin; }

    private float margen() { return Ui.dp(getContext(), 14); }
    private float x(int ms) { return margen() + (getWidth() - 2 * margen()) * ms / total; }

    @Override
    protected void onDraw(Canvas c) {
        float y = getHeight() / 2f, g = Ui.dp(getContext(), 3);
        pincel.setColor(0xFFDDD8E6);
        c.drawRoundRect(margen(), y - g, getWidth() - margen(), y + g, g, g, pincel);
        pincel.setColor(Ui.MORADO);
        c.drawRoundRect(x(inicio), y - g, x(fin), y + g, g, g, pincel);
        c.drawCircle(x(inicio), y, margen() - g / 2, pincel);
        c.drawCircle(x(fin), y, margen() - g / 2, pincel);
    }

    @Override
    public boolean onTouchEvent(MotionEvent e) {
        if (!isEnabled()) return false;
        int accion = e.getActionMasked();
        if (accion == MotionEvent.ACTION_DOWN) {
            float a = Math.abs(e.getX() - x(inicio)), b = Math.abs(e.getX() - x(fin)), z = Ui.dp(getContext(), 28);
            modo = a < z && a <= b ? 1 : b < z ? 2 : 3;   // inicio, final o todo el tramo
            desdeX = e.getX();
            desdeInicio = inicio;
            desdeFin = fin;
            getParent().requestDisallowInterceptTouchEvent(true);
            return true;
        }
        int d = Math.round((e.getX() - desdeX) * total / Math.max(1, getWidth() - 2 * margen()));
        int min = Math.min(MIN_MS, total);
        if (modo == 1) {
            inicio = Math.max(0, Math.min(desdeFin - min, desdeInicio + d));
            fin = Math.min(desdeFin, inicio + Conversor.MAX_MS);
        } else if (modo == 2) {
            fin = Math.min(total, Math.max(desdeInicio + min, desdeFin + d));
            inicio = Math.max(desdeInicio, fin - Conversor.MAX_MS);
        } else {
            int largo = desdeFin - desdeInicio;
            inicio = Math.max(0, Math.min(total - largo, desdeInicio + d));
            fin = inicio + largo;
        }
        invalidate();
        cambio.en(inicio, fin, accion == MotionEvent.ACTION_UP || accion == MotionEvent.ACTION_CANCEL);
        return true;
    }
}

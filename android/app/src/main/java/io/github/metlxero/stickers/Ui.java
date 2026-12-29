package io.github.metlxero.stickers;

import android.content.Context;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.content.res.ColorStateList;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.LinearLayout;
import android.widget.TextView;

/** Piezas comunes de las pantallas. */
final class Ui {
    static final int MORADO = 0xFF7C3AED, TINTA = 0xFF1B1723, SUAVE = 0xFF625C6E, CLARO = 0xFFF0EAFE;

    private Ui() {}

    static int dp(Context c, float v) { return Math.round(v * c.getResources().getDisplayMetrics().density); }

    static TextView texto(Context c, String t, int sp, int color, boolean fuerte) {
        TextView v = new TextView(c);
        v.setText(t);
        v.setTextSize(sp);
        v.setTextColor(color);
        if (fuerte) v.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        return v;
    }

    static TextView boton(Context c, String t, boolean principal, View.OnClickListener alTocar) {
        TextView v = texto(c, t, 16, principal ? Color.WHITE : MORADO, true);
        v.setGravity(Gravity.CENTER);
        v.setMinHeight(dp(c, 52));
        v.setPadding(dp(c, 16), dp(c, 8), dp(c, 16), dp(c, 8));
        GradientDrawable fondo = new GradientDrawable();
        fondo.setCornerRadius(dp(c, 14));
        fondo.setColor(principal ? MORADO : CLARO);
        v.setBackground(new RippleDrawable(ColorStateList.valueOf(principal ? 0x44FFFFFF : 0x337C3AED), fondo, null));
        v.setClickable(true);
        v.setFocusable(true);
        v.setAccessibilityDelegate(new View.AccessibilityDelegate() {
            @Override public void onInitializeAccessibilityNodeInfo(View h, android.view.accessibility.AccessibilityNodeInfo i) {
                super.onInitializeAccessibilityNodeInfo(h, i);
                i.setClassName("android.widget.Button");
            }
        });
        v.setOnClickListener(alTocar);
        return v;
    }

    static void activar(View v, boolean si) {
        v.setEnabled(si);
        v.setAlpha(si ? 1f : 0.45f);
    }

    static LinearLayout columna(Context c) {
        LinearLayout l = new LinearLayout(c);
        l.setOrientation(LinearLayout.VERTICAL);
        return l;
    }

    static void poner(LinearLayout l, View v, int arribaDp) {
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        p.topMargin = dp(l.getContext(), arribaDp);
        l.addView(v, p);
    }
}

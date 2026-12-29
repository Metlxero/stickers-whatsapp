package io.github.metlxero.stickers;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ActivityNotFoundException;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.ImageDecoder;
import android.graphics.drawable.AnimatedImageDrawable;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.media.MediaPlayer;
import android.os.Bundle;
import android.text.InputType;
import android.util.Log;
import android.view.Gravity;
import android.view.View;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.GridLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.PopupMenu;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import java.io.IOException;
import java.util.concurrent.atomic.AtomicBoolean;

/** Los paquetes y el botón para pasarlos a WhatsApp. */
public final class MainActivity extends Activity {
    private static final int ELEGIR = 1, WHATSAPP = 2;
    private static final AtomicBoolean convirtiendo = new AtomicBoolean();
    private LinearLayout lista;
    private MediaPlayer reproductor;

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        lista = Ui.columna(this);
        int m = Ui.dp(this, 20);
        lista.setPadding(m, m, m, m * 2);
        ScrollView s = new ScrollView(this);
        s.addView(lista);
        setContentView(s);
        if (convirtiendo.compareAndSet(false, true)) {
            Context c = getApplicationContext();
            new Thread(() -> {
                try {
                    Paquete.pasarAOpus(c);
                } catch (IOException | RuntimeException e) {
                    Log.w("Stickers", "No se convirtió un sonido", e);
                } finally {
                    convirtiendo.set(false);
                }
            }).start();
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        pintar();
    }

    @Override
    protected void onPause() {
        super.onPause();
        callar();
    }

    private void pintar() {
        lista.removeAllViews();
        Ui.poner(lista, Ui.texto(this, "Stickers", 30, Ui.TINTA, true), 8);
        Ui.poner(lista, Ui.texto(this, "Elige un video, una foto o un enlace de TikTok, recórtalo y pásalo a WhatsApp con hasta 9,9 segundos de sonido.",
                16, Ui.SUAVE, false), 6);
        Ui.poner(lista, Ui.boton(this, "Nuevo sticker", true, v -> elegir()), 20);
        Ui.poner(lista, Ui.boton(this, "Pegar enlace de TikTok", false, v -> pegar()), 8);
        for (Paquete p : Paquete.todos(this)) paquete(p);
    }

    private void paquete(Paquete p) {
        LinearLayout titulos = Ui.columna(this);
        titulos.addView(Ui.texto(this, p.nombre(), 20, Ui.TINTA, true));
        titulos.addView(Ui.texto(this, (p.animado() ? "Con movimiento" : "Imagen fija") + " · " + p.stickers.size() + " de " + Paquete.MAXIMO,
                15, Ui.SUAVE, false));
        LinearLayout cabecera = new LinearLayout(this);
        cabecera.setGravity(Gravity.CENTER_VERTICAL);
        cabecera.addView(titulos, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1));
        TextView opciones = Ui.boton(this, "Opciones", false, v -> opciones(v, p));
        opciones.setContentDescription("Opciones de " + p.nombre());
        cabecera.addView(opciones);
        Ui.poner(lista, cabecera, 32);
        GridLayout g = new GridLayout(this);
        g.setColumnCount(3);
        int lado = (getResources().getDisplayMetrics().widthPixels - Ui.dp(this, 40)) / 3 - Ui.dp(this, 8);
        for (Paquete.Sticker s : p.stickers) g.addView(ficha(p, s), casilla(lado));
        Ui.poner(lista, g, 12);
        int faltan = Paquete.MINIMO - p.stickers.size();
        TextView boton = Ui.boton(this, "Añadir a WhatsApp", true, v -> pasar(p));
        if (faltan > 0) {
            Ui.activar(boton, false);
            Ui.poner(lista, Ui.texto(this, faltan == 1 ? "Falta 1 sticker: WhatsApp pide al menos 3."
                    : "Faltan " + faltan + " stickers: WhatsApp pide al menos 3.", 15, Ui.SUAVE, false), 8);
        }
        Ui.poner(lista, boton, 12);
    }

    private void opciones(View boton, Paquete p) {
        callar();
        PopupMenu m = new PopupMenu(this, boton);
        m.getMenu().add("Cambiar nombre").setOnMenuItemClickListener(x -> {
            Ui.pedirNombre(this, "Cambiar nombre", p.nombre(), n -> { Paquete.renombrar(this, p.id, n); pintar(); });
            return true;
        });
        m.getMenu().add("Borrar paquete").setOnMenuItemClickListener(x -> {
            new AlertDialog.Builder(this).setMessage("¿Borrar «" + p.nombre() + "» y sus stickers de la aplicación?")
                    .setNegativeButton("Cancelar", null)
                    .setPositiveButton("Borrar", (d, w) -> {
                        try {
                            Paquete.borrarPaquete(this, p.id);
                        } catch (IOException e) {
                            Toast.makeText(this, "No se pudo borrar", Toast.LENGTH_SHORT).show();
                        }
                        pintar();
                    }).show();
            return true;
        });
        m.show();
    }

    private GridLayout.LayoutParams casilla(int lado) {
        GridLayout.LayoutParams l = new GridLayout.LayoutParams();
        l.width = l.height = lado;
        int m = Ui.dp(this, 4);
        l.setMargins(m, m, m, m);
        return l;
    }

    private ImageView ficha(Paquete p, Paquete.Sticker s) {
        ImageView v = new ImageView(this);
        GradientDrawable fondo = new GradientDrawable();
        fondo.setCornerRadius(Ui.dp(this, 14));
        fondo.setColor(Ui.CLARO);
        v.setBackground(fondo);
        int m = Ui.dp(this, 8);
        v.setPadding(m, m, m, m);
        try {
            Drawable d = ImageDecoder.decodeDrawable(ImageDecoder.createSource(p.archivo(s.imagen)),
                    (dec, info, src) -> dec.setTargetSize(256, 256));
            v.setImageDrawable(d);
            if (d instanceof AnimatedImageDrawable) ((AnimatedImageDrawable) d).start();
        } catch (IOException e) {
            v.setImageDrawable(null);
        }
        v.setContentDescription(s.sonido == null ? "Sticker sin sonido" : "Sticker con sonido. Toca para oírlo");
        v.setOnClickListener(x -> sonar(p, s));
        v.setOnLongClickListener(x -> { borrar(p, s); return true; });
        return v;
    }

    private void sonar(Paquete anterior, Paquete.Sticker tocado) {
        callar();
        // Al actualizar la app, el sonido puede haber cambiado de formato con la pantalla abierta
        Paquete p = Paquete.abrir(this, anterior.id);
        Paquete.Sticker s = tocado;
        for (Paquete.Sticker x : p.stickers) if (x.imagen.equals(tocado.imagen)) s = x;
        if (s.sonido == null) {
            Toast.makeText(this, "No tiene sonido. Mantén pulsado para borrarlo", Toast.LENGTH_SHORT).show();
            return;
        }
        try {
            reproductor = new MediaPlayer();
            reproductor.setDataSource(p.archivo(s.sonido).getPath());
            reproductor.prepare();
            reproductor.start();
        } catch (IOException e) {
            Toast.makeText(this, "No se pudo reproducir", Toast.LENGTH_SHORT).show();
        }
    }

    private void callar() {
        if (reproductor != null) reproductor.release();
        reproductor = null;
    }

    private void borrar(Paquete p, Paquete.Sticker s) {
        new AlertDialog.Builder(this).setMessage("¿Borrar este sticker de la aplicación?")
                .setNegativeButton("Cancelar", null)
                .setPositiveButton("Borrar", (d, w) -> {
                    try {
                        Paquete.borrar(this, p.id, s.imagen);
                    } catch (IOException e) {
                        Toast.makeText(this, "No se pudo borrar", Toast.LENGTH_SHORT).show();
                    }
                    pintar();
                }).show();
    }

    private void elegir() {
        Intent i = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                .putExtra(Intent.EXTRA_MIME_TYPES, new String[]{"video/*", "image/*"});
        startActivityForResult(i, ELEGIR);
    }

    /** Si el enlace ya está copiado, lo abre; si no, lo pide. */
    private void pegar() {
        ClipboardManager p = getSystemService(ClipboardManager.class);
        ClipData d = p.getPrimaryClip();
        String copiado = d == null || d.getItemCount() == 0 ? null : Enlace.en(d.getItemAt(0).coerceToText(this));
        if (copiado != null) {
            abrirEnlace(copiado);
            return;
        }
        EditText campo = new EditText(this);
        campo.setHint("Enlace de TikTok");
        campo.setSingleLine();
        campo.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        FrameLayout marco = new FrameLayout(this);
        int m = Ui.dp(this, 20);
        marco.setPadding(m, m / 2, m, 0);
        marco.addView(campo);
        new AlertDialog.Builder(this).setMessage("En TikTok toca Compartir y Copiar enlace. Después pégalo aquí.").setView(marco)
                .setNegativeButton("Cancelar", null)
                .setPositiveButton("Abrir", (x, w) -> {
                    String enlace = Enlace.en(campo.getText());
                    if (enlace == null) aviso("Ese no es un enlace de TikTok.");
                    else abrirEnlace(enlace);
                }).show();
    }

    private void abrirEnlace(String enlace) {
        startActivity(new Intent(this, EditorActivity.class).setAction(Intent.ACTION_SEND).setType("text/plain")
                .putExtra(Intent.EXTRA_TEXT, enlace));
    }

    private boolean instalada(String app) {
        try {
            getPackageManager().getPackageInfo(app, 0);
            return true;
        } catch (PackageManager.NameNotFoundException e) {
            return false;
        }
    }

    private void pasar(Paquete anterior) {
        Paquete p = Paquete.abrir(this, anterior.id);
        if (p.tieneM4a() && convirtiendo.get()) {
            aviso("Se están preparando los sonidos. Inténtalo en unos segundos.");
            return;
        }
        String app = instalada("com.whatsapp") ? "com.whatsapp" : instalada("com.whatsapp.w4b") ? "com.whatsapp.w4b" : null;
        if (app == null) {
            aviso("WhatsApp no está instalado en este celular.");
            return;
        }
        Intent i = new Intent("com.whatsapp.intent.action.ENABLE_STICKER_PACK").setPackage(app)
                .putExtra("sticker_pack_id", p.id)
                .putExtra("sticker_pack_authority", StickerProvider.AUTORIDAD)
                .putExtra("sticker_pack_name", p.nombre());
        try {
            startActivityForResult(i, WHATSAPP);
        } catch (ActivityNotFoundException e) {
            aviso("Actualiza WhatsApp y vuelve a intentarlo.");
        }
    }

    private void aviso(String t) {
        new AlertDialog.Builder(this).setMessage(t).setPositiveButton("Entendido", null).show();
    }

    @Override
    protected void onActivityResult(int pedido, int resultado, Intent datos) {
        super.onActivityResult(pedido, resultado, datos);
        if (pedido == ELEGIR && resultado == RESULT_OK && datos != null && datos.getData() != null) {
            startActivity(new Intent(this, EditorActivity.class).setData(datos.getData())
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION));
        } else if (pedido == WHATSAPP && resultado == RESULT_CANCELED && datos != null) {
            String error = datos.getStringExtra("validation_error");
            if (error != null) aviso("WhatsApp no aceptó el paquete:\n" + error);
        }
    }
}

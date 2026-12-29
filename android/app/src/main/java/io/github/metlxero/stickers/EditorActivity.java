package io.github.metlxero.stickers;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.RectF;
import android.media.MediaPlayer;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.TextUtils;
import android.view.TextureView;
import android.view.View;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.io.File;
import java.io.IOException;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Recorta un video o una foto, elige su sonido y lo guarda como sticker. */
public final class EditorActivity extends Activity {
    private static final int ELEGIR_SONIDO = 1;
    private final ExecutorService trabajo = Executors.newSingleThreadExecutor();
    private final Handler pantalla = new Handler(Looper.getMainLooper());
    private Uri origen, sonido;
    private boolean esVideo, fija, bajando, ocupado, conSonido, visible;
    private Bitmap cuadro;
    private int pedidoCuadro, ultimoInicio;
    private MediaPlayer reproductor;   // el sonido de una imagen fija
    private Previa previa;             // el video con movimiento

    private LinearLayout columna;
    private RecorteView recorte;
    private TramoView tramo;
    private TextView tiempo, estado, tipo, escuchar, cambiarSonido, destino, crear;
    private Paquete elegidoAnimado, elegidoFijo;   // si no se elige, el último usado

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        Intent i = getIntent();
        String tipoEnviado = i.getType();
        if (Intent.ACTION_SEND.equals(i.getAction()) && tipoEnviado != null && tipoEnviado.startsWith("text/")) {
            construir();
            String enlace = Enlace.en(i.getCharSequenceExtra(Intent.EXTRA_TEXT));
            if (enlace == null) {
                fallo("Ahí no hay ningún enlace de TikTok.");
                return;
            }
            ocupado(true, "Preparando la descarga…");
            bajando = true;
            trabajo.execute(() -> bajar(enlace));
            return;
        }
        origen = Intent.ACTION_SEND.equals(i.getAction()) ? i.getParcelableExtra(Intent.EXTRA_STREAM) : i.getData();
        construir();
        if (origen == null || !"content".equals(origen.getScheme())) {
            fallo("No llegó ningún archivo.");
            return;
        }
        ocupado(true, "Abriendo…");
        trabajo.execute(this::abrir);
    }

    private void construir() {
        LinearLayout l = columna = Ui.columna(this);
        int m = Ui.dp(this, 20);
        l.setPadding(m, m, m, m * 2);
        Ui.poner(l, Ui.texto(this, "Nuevo sticker", 26, Ui.TINTA, true), 4);
        FrameLayout vista = new FrameLayout(this);
        TextureView video = new TextureView(this);
        previa = new Previa(video, si -> recorte.sobreVideo(si));
        recorte = new RecorteView(this, previa::marco);
        vista.addView(video);
        vista.addView(recorte);
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(-1, Ui.dp(this, 340));
        p.topMargin = Ui.dp(this, 12);
        l.addView(vista, p);

        LinearLayout fila = new LinearLayout(this);
        fila.addView(Ui.boton(this, "Cuadrado", false, v -> recorte.cuadrado()), mitad(0));
        fila.addView(Ui.boton(this, "Quitar recorte", false, v -> recorte.todo()), mitad(8));
        Ui.poner(l, fila, 8);
        tipo = Ui.boton(this, "", false, v -> { callar(); fija = !fija; textos(); });
        Ui.poner(l, tipo, 8);

        tiempo = Ui.texto(this, "", 16, Ui.TINTA, true);
        Ui.poner(l, tiempo, 20);
        tramo = new TramoView(this, this::cambio);
        l.addView(tramo, new LinearLayout.LayoutParams(-1, Ui.dp(this, 48)));
        LinearLayout audio = new LinearLayout(this);
        escuchar = Ui.boton(this, "Escuchar", false, v -> escuchar());
        cambiarSonido = Ui.boton(this, "", false, v -> elegirSonido());
        audio.addView(escuchar, mitad(0));
        audio.addView(cambiarSonido, mitad(8));
        Ui.poner(l, audio, 4);

        estado = Ui.texto(this, "", 15, Ui.SUAVE, false);
        estado.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        Ui.poner(l, estado, 16);
        destino = Ui.boton(this, "", false, v -> elegirPaquete());
        destino.setMaxLines(1);   // setSingleLine le quitaría la altura mínima
        destino.setEllipsize(TextUtils.TruncateAt.END);
        Ui.poner(l, destino, 8);
        crear = Ui.boton(this, "Crear sticker", true, v -> crear());
        Ui.poner(l, crear, 8);
        ScrollView s = new ScrollView(this);
        s.addView(l);
        setContentView(s);
        mostrar(false);
    }

    /** Hasta que se abre el archivo solo se ven el título y el estado. */
    private void mostrar(boolean si) {
        for (int i = 1; i < columna.getChildCount(); i++) {
            View v = columna.getChildAt(i);
            if (v != estado) v.setVisibility(si ? View.VISIBLE : View.GONE);
        }
    }

    private LinearLayout.LayoutParams mitad(int izquierda) {
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(0, -1, 1);
        p.leftMargin = Ui.dp(this, izquierda);
        return p;
    }

    private void bajar(String enlace) {
        try {
            File video = Enlace.descargar(this, enlace, t -> pantalla.post(() -> estado.setText(t)));
            pantalla.post(() -> { bajando = false; estado.setText("Abriendo…"); });
            origen = Uri.fromFile(video);
            abrir();
        } catch (IOException e) {
            pantalla.post(() -> { bajando = false; fallo(e.getMessage()); });
        }
    }

    private void abrir() {
        try {
            // Solo lo que descarga la propia app llega como archivo
            String mime = "file".equals(origen.getScheme()) ? "video/mp4" : getContentResolver().getType(origen);
            boolean video = mime != null && mime.startsWith("video/");
            int duracion = video ? Conversor.duracion(this, origen) : 0;
            if (video && duracion < 200) throw new IOException("El video es demasiado corto");
            Bitmap b = video ? Conversor.cuadroEn(this, origen, 0) : Conversor.abrirFoto(this, origen);
            boolean suena = video && Sonido.tiene(this, origen);
            pantalla.post(() -> {
                if (isDestroyed()) return;
                esVideo = video;
                fija = !video;
                sonido = suena ? origen : null;
                cuadro = b;
                recorte.imagen(b);
                mostrar(true);
                ocupado(false, "");
                tramo.total(video ? duracion : 1);
                textos();
            });
        } catch (IOException | RuntimeException e) {
            pantalla.post(() -> fallo("Ese archivo no se puede abrir. Prueba con otro video o foto."));
        }
    }

    private void textos() {
        tipo.setText(fija ? "Imagen fija (toca para darle movimiento)" : "Con movimiento (toca para imagen fija)");
        tipo.setVisibility(esVideo ? View.VISIBLE : View.GONE);
        boolean hayTramo = esVideo || sonido != null;
        tramo.setVisibility(hayTramo ? View.VISIBLE : View.GONE);
        tiempo.setVisibility(hayTramo ? View.VISIBLE : View.GONE);
        cambiarSonido.setText(sonido == null ? "Poner sonido" : "Cambiar sonido");
        // En un video con movimiento, el sonido es el suyo: así imagen y audio van juntos
        cambiarSonido.setVisibility(fija ? View.VISIBLE : View.GONE);
        escuchar.setVisibility(sonido == null ? View.GONE : View.VISIBLE);
        if (!fija && sonido != null && !sonido.equals(origen)) {
            ocupado(true, "Abriendo…");
            trabajo.execute(() -> {
                boolean suena = Sonido.tiene(this, origen);
                int d;
                try {
                    d = Conversor.duracion(this, origen);
                } catch (IOException e) {
                    d = 1000;
                }
                int total = d;
                pantalla.post(() -> { sonido = suena ? origen : null; ocupado(false, ""); tramo.total(total); textos(); });
            });
        }
        destino.setText("Paquete: " + paquete().nombre());
        if (seMueve()) animar(); else previa.parar();
    }

    private Paquete paquete() {
        Paquete p = fija ? elegidoFijo : elegidoAnimado;
        return p == null ? Paquete.ultimo(this, !fija) : p;
    }

    private void ponerPaquete(Paquete p) {
        if (p.animado()) elegidoAnimado = p; else elegidoFijo = p;
        destino.setText("Paquete: " + p.nombre());
    }

    /** Solo salen los de su tipo: WhatsApp no deja mezclar fijos y animados. */
    private void elegirPaquete() {
        boolean animado = !fija;
        List<Paquete> l = Paquete.opciones(this, animado);
        String[] nombres = new String[l.size() + 1];
        for (int i = 0; i < l.size(); i++) nombres[i] = l.get(i).nombre();
        nombres[l.size()] = "Paquete nuevo…";
        new AlertDialog.Builder(this).setTitle("¿En qué paquete va?").setItems(nombres, (d, i) -> {
            if (i < l.size()) ponerPaquete(l.get(i));
            else Ui.pedirNombre(this, "Paquete nuevo", "",
                    n -> ponerPaquete(Paquete.nuevo(this, Paquete.revisar(this, n, animado, null), animado)));
        }).setNegativeButton("Cancelar", null).show();
    }

    private boolean seMueve() { return esVideo && !fija && (sonido == null || sonido.equals(origen)); }

    /** Con movimiento, el fragmento se ve en bucle tal como quedará. */
    private void animar() {
        if (visible && seMueve() && !ocupado) previa.ver(origen, tramo.inicio(), tramo.fin(), conSonido);
    }

    private void cambio(int inicio, int fin, boolean soltado) {
        tiempo.setText(String.format(Locale.getDefault(), "Del segundo %.1f al %.1f (dura %.1f)",
                inicio / 1000f, fin / 1000f, (fin - inicio) / 1000f));
        int visto = inicio != ultimoInicio ? inicio : fin;
        ultimoInicio = inicio;
        if (!soltado) {
            if (seMueve()) previa.mostrar(visto); else callar();
            return;
        }
        if (seMueve()) animar(); else callar();
        boolean delVideo = esVideo && (sonido == null || sonido.equals(origen));
        if (!delVideo) return;
        int pedido = ++pedidoCuadro;
        trabajo.execute(() -> {
            if (pedido != pedidoCuadro) return;
            try {
                Bitmap b = Conversor.cuadroEn(this, origen, inicio);
                pantalla.post(() -> { if (pedido == pedidoCuadro) { cuadro = b; recorte.imagen(b); } });
            } catch (IOException | RuntimeException e) {
                // se queda la imagen anterior
            }
        });
    }

    private void escuchar() {
        if (seMueve()) {
            conSonido = !conSonido;
            escuchar.setText(conSonido ? "Silenciar" : "Escuchar");
            animar();
            return;
        }
        if (reproductor != null) { callar(); return; }
        try {
            reproductor = new MediaPlayer();
            reproductor.setDataSource(this, sonido);
            reproductor.prepare();
            reproductor.setOnSeekCompleteListener(r -> r.start());
            reproductor.seekTo(tramo.inicio(), MediaPlayer.SEEK_CLOSEST);
            escuchar.setText("Parar");
            pantalla.postDelayed(parar, tramo.fin() - tramo.inicio());
        } catch (IOException | RuntimeException e) {
            callar();
            estado.setText("No se pudo reproducir el sonido.");
        }
    }

    private final Runnable parar = this::callar;

    private void callar() {
        pantalla.removeCallbacks(parar);
        if (reproductor != null) reproductor.release();
        reproductor = null;
        conSonido = false;
        escuchar.setText("Escuchar");
    }

    private void elegirSonido() {
        callar();
        startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                .putExtra(Intent.EXTRA_MIME_TYPES, new String[]{"audio/*", "video/*"}), ELEGIR_SONIDO);
    }

    @Override
    protected void onActivityResult(int pedido, int resultado, Intent datos) {
        super.onActivityResult(pedido, resultado, datos);
        if (pedido != ELEGIR_SONIDO || resultado != RESULT_OK || datos == null || datos.getData() == null) return;
        Uri nuevo = datos.getData();
        ocupado(true, "Abriendo el sonido…");
        trabajo.execute(() -> {
            int d = 0;
            try {
                if (Sonido.tiene(this, nuevo)) d = Conversor.duracion(this, nuevo);
            } catch (IOException e) {
                // se avisa abajo
            }
            int total = d;
            pantalla.post(() -> {
                ocupado(false, total > 0 ? "" : "Ese archivo no tiene sonido.");
                if (total <= 0) return;
                sonido = nuevo;
                tramo.total(total);
                textos();
            });
        });
    }

    private void crear() {
        callar();
        previa.parar();
        ocupado(true, "Creando… 0 %");
        int inicio = tramo.inicio(), fin = tramo.fin();
        RectF r = recorte.recorte();
        boolean quieta = fija;
        Uri audio = sonido;
        Bitmap imagen = cuadro;
        Paquete paquete = paquete();
        trabajo.execute(() -> {
            File temporal = new File(getCacheDir(), "sonido.opus");
            try {
                Bitmap icono = Conversor.encuadrar(imagen, r);
                byte[] webp = quieta ? Conversor.fijo(icono) : Conversor.animado(this, origen, inicio, fin, r,
                        n -> pantalla.post(() -> estado.setText("Creando… " + n + " %")));
                if (audio != null) Sonido.guardar(this, audio, inicio, fin, temporal);
                Paquete.anadir(this, paquete, webp, audio == null ? null : temporal, icono);
                pantalla.post(() -> {
                    if (isDestroyed()) return;
                    startActivity(new Intent(this, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP));
                    finish();
                });
            } catch (IOException | RuntimeException | OutOfMemoryError e) {
                String motivo = e instanceof IOException ? e.getMessage() : "Prueba con un fragmento más corto";
                pantalla.post(() -> {
                    if (isDestroyed()) return;
                    ocupado(false, "No se pudo crear. " + motivo + ".");
                    animar();
                });
            }
        });
    }

    private void ocupado(boolean si, String texto) {
        ocupado = si;
        estado.setText(texto);
        for (View v : new View[]{crear, tipo, escuchar, cambiarSonido, destino, tramo}) Ui.activar(v, !si);
        recorte.setEnabled(!si);
        if (si) getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        else getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
    }

    private void fallo(String texto) {
        ocupado(true, texto);
        getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        tiempo.setText("");
    }

    @Override
    protected void onResume() {
        super.onResume();
        visible = true;
        animar();
    }

    @Override
    protected void onPause() {
        super.onPause();
        visible = false;
        callar();
        previa.parar();
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        if (bajando) Enlace.cancelar();
        trabajo.shutdown();
    }
}

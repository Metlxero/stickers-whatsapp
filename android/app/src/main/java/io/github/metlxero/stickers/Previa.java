package io.github.metlxero.stickers;

import android.graphics.Matrix;
import android.graphics.RectF;
import android.graphics.SurfaceTexture;
import android.media.MediaPlayer;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.view.Surface;
import android.view.TextureView;

import java.io.IOException;

/** Reproduce en el editor el fragmento elegido, en bucle, sin tener que crear el sticker. */
final class Previa implements TextureView.SurfaceTextureListener {
    interface Visible { void es(boolean si); }

    private final Handler pantalla = new Handler(Looper.getMainLooper());
    private final TextureView vista;
    private final Visible visible;
    private final RectF marco = new RectF();
    private MediaPlayer reproductor;
    private Surface superficie;
    private Uri video;
    private int inicio, fin, pendiente = -1;
    private boolean listo, buscando, enMarcha, conSonido, seVe;

    /** `visible` avisa cuando hay video en pantalla; mientras no lo haya, se ve la imagen quieta. */
    Previa(TextureView vista, Visible visible) {
        this.vista = vista;
        this.visible = visible;
        vista.setOpaque(false);
        vista.setSurfaceTextureListener(this);
    }

    /** El sitio que ocupa la imagen dentro de la vista. */
    void marco(RectF nuevo) {
        marco.set(nuevo);
        colocar();
    }

    private void colocar() {
        if (marco.isEmpty() || vista.getWidth() == 0) return;
        Matrix m = new Matrix();
        m.setRectToRect(new RectF(0, 0, vista.getWidth(), vista.getHeight()), marco, Matrix.ScaleToFit.FILL);
        vista.setTransform(m);
    }

    void ver(Uri uri, int inicio, int fin, boolean conSonido) {
        if (!uri.equals(video)) parar();
        video = uri;
        this.inicio = inicio;
        this.fin = fin;
        this.conSonido = conSonido;
        enMarcha = true;
        if (reproductor == null) { pendiente = inicio; abrir(); } else buscar(inicio);
    }

    /** Enseña un instante mientras se arrastra la barra. */
    void mostrar(int ms) {
        if (reproductor == null) return;
        enMarcha = false;
        buscar(ms);
    }

    /** Suelta el video: así el celular tiene libre el decodificador para crear el sticker. */
    void parar() {
        pantalla.removeCallbacks(vigilar);
        MediaPlayer r = reproductor;
        reproductor = null;
        video = null;
        pendiente = -1;
        listo = buscando = enMarcha = false;
        if (r != null) r.release();
        if (superficie != null) superficie.release();
        superficie = null;
        if (seVe) { seVe = false; visible.es(false); }
    }

    private void abrir() {
        if (!vista.isAvailable()) return;   // se abre en cuanto la vista esté lista
        MediaPlayer r = reproductor = new MediaPlayer();
        try {
            r.setDataSource(vista.getContext(), video);
            superficie = new Surface(vista.getSurfaceTexture());
            r.setSurface(superficie);
            r.setOnPreparedListener(p -> {
                if (p != reproductor) return;
                listo = true;
                buscar(pendiente >= 0 ? pendiente : inicio);
            });
            r.setOnSeekCompleteListener(p -> { if (p == reproductor) encontrado(); });
            r.setOnCompletionListener(p -> { if (p == reproductor && enMarcha && !buscando) buscar(inicio); });
            r.setOnErrorListener((p, que, extra) -> { if (p == reproductor) parar(); return true; });
            r.prepareAsync();
        } catch (IOException | RuntimeException e) {
            parar();   // se queda la imagen quieta
        }
    }

    /** Cada búsqueda espera a la anterior; si llegan varias, solo cuenta la última. */
    private void buscar(int ms) {
        pantalla.removeCallbacks(vigilar);
        pendiente = ms;
        if (!listo || buscando) return;
        try {
            if (reproductor.isPlaying()) reproductor.pause();
            pendiente = -1;
            buscando = true;
            reproductor.seekTo(ms, MediaPlayer.SEEK_CLOSEST);
        } catch (RuntimeException e) {
            parar();
        }
    }

    private void encontrado() {
        buscando = false;
        if (pendiente >= 0) { buscar(pendiente); return; }
        if (!enMarcha) return;
        try {
            float v = conSonido ? 1 : 0;
            reproductor.setVolume(v, v);
            reproductor.start();
            // Recién empezado, algunos celulares todavía dan la posición anterior
            pantalla.postDelayed(vigilar, 200);
        } catch (RuntimeException e) {
            parar();
        }
    }

    private final Runnable vigilar = new Runnable() {
        @Override public void run() {
            if (reproductor == null || !enMarcha || buscando) return;
            try {
                if (reproductor.getCurrentPosition() >= fin) buscar(inicio);
                else pantalla.postDelayed(this, 30);
            } catch (RuntimeException e) {
                parar();
            }
        }
    };

    @Override public void onSurfaceTextureAvailable(SurfaceTexture s, int w, int h) {
        colocar();
        if (video != null && reproductor == null) abrir();
    }

    @Override public void onSurfaceTextureSizeChanged(SurfaceTexture s, int w, int h) { colocar(); }

    @Override public boolean onSurfaceTextureDestroyed(SurfaceTexture s) {
        parar();
        return true;
    }

    @Override public void onSurfaceTextureUpdated(SurfaceTexture s) {
        if (seVe || !listo) return;
        seVe = true;
        visible.es(true);
    }
}

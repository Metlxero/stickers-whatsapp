package io.github.metlxero.stickers;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.ImageDecoder;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.RectF;
import android.media.MediaMetadataRetriever;
import android.net.Uri;
import android.util.Log;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;

/** Convierte videos y fotos en stickers que cumplen los límites de WhatsApp. */
final class Conversor {
    static final int LADO = 512;
    static final int MAX_MS = 9900;   // WhatsApp admite 10 s; el margen evita pasarse por centésimas
    static final int MAX_ANIMADO = 500 * 1024;
    static final int MAX_FIJO = 100 * 1024;
    private static final int CUADROS_POR_SEGUNDO = 10;

    interface Avance { void en(int porcentaje); }

    private Conversor() {}

    static Bitmap abrirFoto(Context c, Uri uri) throws IOException {
        Bitmap b = ImageDecoder.decodeBitmap(ImageDecoder.createSource(c.getContentResolver(), uri), (d, info, src) -> {
            d.setAllocator(ImageDecoder.ALLOCATOR_SOFTWARE);
            int mayor = Math.max(info.getSize().getWidth(), info.getSize().getHeight());
            if (mayor > 1600) d.setTargetSampleSize((mayor + 1599) / 1600);
        });
        return b.getConfig() == Bitmap.Config.ARGB_8888 ? b : b.copy(Bitmap.Config.ARGB_8888, false);
    }

    /** `recorte` va de 0 a 1. Lo que no sea cuadrado queda centrado sobre transparente. */
    static Bitmap encuadrar(Bitmap origen, RectF recorte) {
        Rect de = new Rect(
                Math.round(recorte.left * origen.getWidth()), Math.round(recorte.top * origen.getHeight()),
                Math.round(recorte.right * origen.getWidth()), Math.round(recorte.bottom * origen.getHeight()));
        float escala = Math.min((float) LADO / de.width(), (float) LADO / de.height());
        int ancho = Math.round(de.width() * escala), alto = Math.round(de.height() * escala);
        int x = (LADO - ancho) / 2, y = (LADO - alto) / 2;
        Bitmap b = Bitmap.createBitmap(LADO, LADO, Bitmap.Config.ARGB_8888);
        new Canvas(b).drawBitmap(origen, de, new Rect(x, y, x + ancho, y + alto), new Paint(Paint.FILTER_BITMAP_FLAG));
        return b;
    }

    @SuppressWarnings("deprecation")   // WEBP con calidad menor de 100 es con pérdida en todas las versiones
    static byte[] fijo(Bitmap imagen) throws IOException {
        for (int calidad = 90; calidad >= 10; calidad -= 20) {
            ByteArrayOutputStream s = new ByteArrayOutputStream();
            imagen.compress(Bitmap.CompressFormat.WEBP, calidad, s);
            if (s.size() <= MAX_FIJO) return s.toByteArray();
        }
        throw new IOException("La imagen no cabe en 100 KB");
    }

    static byte[] animado(Context c, Uri video, int inicioMs, int finMs, RectF recorte, Avance avance) throws IOException {
        int duracion = Math.min(finMs - inicioMs, MAX_MS);
        int total = Math.max(2, Math.round(duracion * CUADROS_POR_SEGUNDO / 1000f));
        List<Bitmap> cuadros;
        try {
            cuadros = Fotogramas.leer(c, video, inicioMs, duracion, total, recorte, avance);
        } catch (IOException e) {
            Log.w("Stickers", "Se leerá de uno en uno", e);
            cuadros = unoAUno(c, video, inicioMs, duracion, total, recorte, avance);
        }
        int[][] intentos = {{1, 60}, {1, 35}, {1, 18}, {2, 30}, {2, 12}, {3, 8}, {4, 2}};   // salto, calidad
        for (int i = 0; i < intentos.length; i++) {
            byte[] datos = Webp.animar(cuadros, duracion, intentos[i][0], intentos[i][1]);
            if (Webp.cuadros(datos) < 2) {
                marcar(cuadros);
                datos = Webp.animar(cuadros, duracion, intentos[i][0], intentos[i][1]);
            }
            avance.en(70 + 25 * (i + 1) / intentos.length);
            if (datos.length <= MAX_ANIMADO) return datos;
        }
        throw new IOException("El video tiene demasiado movimiento. Prueba con un fragmento más corto");
    }

    /** Lento, pero Android abre así cualquier video que sepa reproducir. */
    static List<Bitmap> unoAUno(Context c, Uri video, int inicioMs, int duracion, int total, RectF recorte,
                                Avance avance) throws IOException {
        List<Bitmap> cuadros = new ArrayList<>(total);
        try (CerrableRetriever r = new CerrableRetriever()) {
            r.setDataSource(c, video);
            for (int i = 0; i < total; i++) {
                long us = (inicioMs + (long) duracion * i / total) * 1000L;
                Bitmap b = r.getScaledFrameAtTime(us, MediaMetadataRetriever.OPTION_CLOSEST, 960, 960);
                if (b == null && !cuadros.isEmpty()) {
                    cuadros.add(cuadros.get(cuadros.size() - 1).copy(Bitmap.Config.ARGB_8888, true));
                } else if (b != null) {
                    cuadros.add(encuadrar(b, recorte));
                    b.recycle();
                }
                avance.en(70 * (i + 1) / total);
            }
        }
        if (cuadros.size() < 2) throw new IOException("No se pudieron leer las imágenes del video");
        return cuadros;
    }

    /**
     * Un video quieto acaba en un solo cuadro y WhatsApp rechazaría el paquete entero.
     * Cambiar apenas la transparencia de una esquina, sin que se note, mantiene dos cuadros.
     */
    private static void marcar(List<Bitmap> cuadros) {
        for (int i = cuadros.size() / 2; i < cuadros.size(); i++) {
            Bitmap b = cuadros.get(i);
            int color = b.getPixel(0, 0);
            b.setPixel(0, 0, (color & 0xFFFFFF) | (color >>> 24 < 128 ? 1 : 254) << 24);
        }
    }

    static Bitmap cuadroEn(Context c, Uri video, int ms) throws IOException {
        try (CerrableRetriever r = new CerrableRetriever()) {
            r.setDataSource(c, video);
            Bitmap b = r.getScaledFrameAtTime(ms * 1000L, MediaMetadataRetriever.OPTION_CLOSEST, 960, 960);
            if (b == null) throw new IOException("No se pudo leer el video");
            return b.getConfig() == Bitmap.Config.ARGB_8888 ? b : b.copy(Bitmap.Config.ARGB_8888, false);
        }
    }

    /** Duración en milisegundos de un video o un audio. */
    static int duracion(Context c, Uri uri) throws IOException {
        try (CerrableRetriever r = new CerrableRetriever()) {
            r.setDataSource(c, uri);
            String d = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION);
            return d == null ? 0 : Integer.parseInt(d);
        } catch (RuntimeException e) {
            throw new IOException("Ese archivo no se puede leer", e);
        }
    }

    /** MediaMetadataRetriever solo se puede cerrar con `try` desde Android 10. */
    private static final class CerrableRetriever extends MediaMetadataRetriever {
        @Override public void close() {
            try {
                release();
            } catch (Exception ignorada) {
                // no hay nada que hacer al cerrar
            }
        }
    }
}

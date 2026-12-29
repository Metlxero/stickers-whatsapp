package io.github.metlxero.stickers;

import android.graphics.Bitmap;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.List;

/** Crea WebP animados con libwebp. */
final class Webp {
    static {
        System.loadLibrary("webp_jni");
    }

    private Webp() {}

    private static native long abrir(int ancho, int alto, int calidad);
    private static native boolean cuadro(long animacion, Bitmap imagen, int milisegundo);
    private static native byte[] terminar(long animacion, int final_);
    private static native void cerrar(long animacion);

    /** Usa uno de cada `salto` cuadros. Todos deben medir lo mismo y ser ARGB_8888. */
    static byte[] animar(List<Bitmap> cuadros, int duracionMs, int salto, int calidad) throws IOException {
        Bitmap primero = cuadros.get(0);
        long a = abrir(primero.getWidth(), primero.getHeight(), calidad);
        if (a == 0) throw new IOException("No se pudo iniciar la animación");
        try {
            for (int i = 0; i < cuadros.size(); i += salto) {
                if (!cuadro(a, cuadros.get(i), (int) ((long) duracionMs * i / cuadros.size()))) {
                    throw new IOException("No se pudo añadir un cuadro");
                }
            }
            byte[] datos = terminar(a, duracionMs);
            if (datos == null) throw new IOException("No se pudo terminar la animación");
            return datos;
        } finally {
            cerrar(a);
        }
    }

    /** Cuadros de un WebP animado; 0 si es una imagen fija. */
    static int cuadros(byte[] webp) {
        ByteBuffer b = ByteBuffer.wrap(webp).order(ByteOrder.LITTLE_ENDIAN);
        int n = 0;
        for (long p = 12; p + 8 <= webp.length; ) {
            if (b.getInt((int) p) == 0x464D4E41) n++;   // "ANMF"
            long tam = b.getInt((int) p + 4) & 0xFFFFFFFFL;
            p += 8 + tam + (tam & 1);
        }
        return n;
    }
}

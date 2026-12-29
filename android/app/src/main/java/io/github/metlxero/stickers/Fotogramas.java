package io.github.metlxero.stickers;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.ImageFormat;
import android.graphics.Rect;
import android.graphics.RectF;
import android.media.Image;
import android.media.MediaCodec;
import android.media.MediaCodecInfo;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.net.Uri;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.List;

/**
 * Lee las imágenes de un video de corrido, ya recortadas a 512x512. Pedirlas de una en una
 * obliga a Android a descifrar otra vez el video desde atrás y tarda muchas veces más.
 */
final class Fotogramas {
    private static final long ESPERA_US = 10_000, LIMITE_NS = 10_000_000_000L;
    private static final int LADO = Conversor.LADO;

    private final byte[][] datos = new byte[3][];
    private final int[] pixeles = new int[LADO * LADO];

    private Fotogramas() {}

    /** Falla con los videos que no sabe leer (HDR, formatos raros): entonces hay que ir de uno en uno. */
    static List<Bitmap> leer(Context c, Uri video, int inicioMs, int duracionMs, int total, RectF recorte,
                             Conversor.Avance avance) throws IOException {
        MediaExtractor e = new MediaExtractor();
        MediaCodec codec = null;
        try {
            e.setDataSource(c, video, null);
            int pista = pista(e);
            if (pista < 0) throw new IOException("No tiene imagen");
            e.selectTrack(pista);
            MediaFormat formato = e.getTrackFormat(pista);
            int giro = formato.containsKey(MediaFormat.KEY_ROTATION) ? formato.getInteger(MediaFormat.KEY_ROTATION) : 0;
            formato.setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible);
            codec = MediaCodec.createDecoderByType(formato.getString(MediaFormat.KEY_MIME));
            codec.configure(formato, null, null, 0);
            codec.start();
            e.seekTo(inicioMs * 1000L, MediaExtractor.SEEK_TO_PREVIOUS_SYNC);
            return new Fotogramas().recorrer(e, codec, giro, inicioMs, duracionMs, total, recorte, avance);
        } catch (RuntimeException ex) {
            throw new IOException("No se pudo leer el video de corrido", ex);
        } finally {
            if (codec != null) codec.release();
            e.release();
        }
    }

    private static int pista(MediaExtractor e) {
        for (int i = 0; i < e.getTrackCount(); i++) {
            String tipo = e.getTrackFormat(i).getString(MediaFormat.KEY_MIME);
            if (tipo != null && tipo.startsWith("video/")) return i;
        }
        return -1;
    }

    private List<Bitmap> recorrer(MediaExtractor e, MediaCodec codec, int giro, int inicioMs, int duracionMs, int total,
                                  RectF recorte, Conversor.Avance avance) throws IOException {
        List<Bitmap> cuadros = new ArrayList<>(total);
        MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
        MediaFormat salida = codec.getOutputFormat();
        boolean sinEntrada = false, fin = false;
        long ultimo = System.nanoTime();
        while (!fin && cuadros.size() < total) {
            if (!sinEntrada) {
                int i = codec.dequeueInputBuffer(ESPERA_US);
                if (i >= 0) {
                    int n = e.readSampleData(codec.getInputBuffer(i), 0);
                    sinEntrada = n < 0;
                    codec.queueInputBuffer(i, 0, Math.max(0, n), sinEntrada ? 0 : e.getSampleTime(),
                            sinEntrada ? MediaCodec.BUFFER_FLAG_END_OF_STREAM : 0);
                    if (!sinEntrada) e.advance();
                }
            }
            int o = codec.dequeueOutputBuffer(info, ESPERA_US);
            if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                salida = codec.getOutputFormat();
            } else if (o >= 0) {
                ultimo = System.nanoTime();
                fin = (info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0;
                Bitmap b = null;
                while (info.size > 0 && cuadros.size() < total
                        && (inicioMs + (long) duracionMs * cuadros.size() / total) * 1000L <= info.presentationTimeUs) {
                    if (b == null) {
                        Image imagen = codec.getOutputImage(o);
                        if (imagen == null) throw new IOException("El video no da imágenes");
                        b = pintar(imagen, salida, giro, recorte);
                        imagen.close();
                    } else {
                        b = b.copy(Bitmap.Config.ARGB_8888, true);
                    }
                    cuadros.add(b);
                    avance.en(70 * cuadros.size() / total);
                }
                codec.releaseOutputBuffer(o, false);
            }
            if (System.nanoTime() - ultimo > LIMITE_NS) throw new IOException("El video no responde");
        }
        if (cuadros.isEmpty()) throw new IOException("El video no tiene imágenes en ese fragmento");
        while (cuadros.size() < total) {   // el video acaba un poco antes que el sonido
            cuadros.add(cuadros.get(cuadros.size() - 1).copy(Bitmap.Config.ARGB_8888, true));
        }
        return cuadros;
    }

    private static int valor(MediaFormat f, String clave, int siNoEsta) {
        return f.containsKey(clave) ? f.getInteger(clave) : siNoEsta;
    }

    /** Pasa de YUV a RGB solo los puntos que se van a ver. */
    private Bitmap pintar(Image imagen, MediaFormat f, int giro, RectF recorte) throws IOException {
        int curva = valor(f, MediaFormat.KEY_COLOR_TRANSFER, MediaFormat.COLOR_TRANSFER_SDR_VIDEO);
        if (imagen.getFormat() != ImageFormat.YUV_420_888 || curva == MediaFormat.COLOR_TRANSFER_HLG
                || curva == MediaFormat.COLOR_TRANSFER_ST2084) throw new IOException("Video HDR");
        Rect r = imagen.getCropRect();
        int w = r.width(), h = r.height();
        int norma = valor(f, MediaFormat.KEY_COLOR_STANDARD, 0);
        boolean bt709 = norma == MediaFormat.COLOR_STANDARD_BT709 || norma == 0 && Math.min(w, h) >= 720;
        boolean completo = valor(f, MediaFormat.KEY_COLOR_RANGE, 0) == MediaFormat.COLOR_RANGE_FULL;
        float ky = completo ? 1 : 255f / 219, kc = completo ? 1 : 255f / 224;
        float rv = kc * (bt709 ? 1.5748f : 1.402f), gu = kc * (bt709 ? 0.1873f : 0.3441f);
        float gv = kc * (bt709 ? 0.4681f : 0.7141f), bu = kc * (bt709 ? 1.8556f : 1.772f);

        Image.Plane[] planos = imagen.getPlanes();
        int[] fila = new int[3], paso = new int[3];
        for (int i = 0; i < 3; i++) {
            ByteBuffer b = planos[i].getBuffer();
            b.rewind();
            if (datos[i] == null || datos[i].length < b.remaining()) datos[i] = new byte[b.remaining()];
            b.get(datos[i], 0, b.remaining());
            fila[i] = planos[i].getRowStride();
            paso[i] = planos[i].getPixelStride();
        }

        boolean tumbado = giro % 180 != 0;
        float dw = tumbado ? h : w, dh = tumbado ? w : h;   // medidas tal como se ve
        float cw = recorte.width() * dw, ch = recorte.height() * dh;
        float escala = Math.min(LADO / cw, LADO / ch);
        int ancho = Math.round(cw * escala), alto = Math.round(ch * escala);
        int x0 = (LADO - ancho) / 2, y0 = (LADO - alto) / 2;
        float d = Math.max(1, 1 / escala) / 4;   // cuatro muestras por punto suavizan al reducir
        java.util.Arrays.fill(pixeles, 0);
        for (int oy = 0; oy < alto; oy++) {
            float vy = recorte.top * dh + (oy + 0.5f) / escala;
            for (int ox = 0; ox < ancho; ox++) {
                float vx = recorte.left * dw + (ox + 0.5f) / escala;
                float sx, sy;
                switch (giro) {
                    case 90: sx = vy; sy = h - vx; break;
                    case 180: sx = w - vx; sy = h - vy; break;
                    case 270: sx = w - vy; sy = vx; break;
                    default: sx = vx; sy = vy;
                }
                int xa = r.left + entre(sx - d, w), xb = r.left + entre(sx + d, w);
                int ya = (r.top + entre(sy - d, h)) * fila[0], yb = (r.top + entre(sy + d, h)) * fila[0];
                int suma = (datos[0][ya + xa * paso[0]] & 255) + (datos[0][ya + xb * paso[0]] & 255)
                        + (datos[0][yb + xa * paso[0]] & 255) + (datos[0][yb + xb * paso[0]] & 255);
                int cx = (r.left + entre(sx, w)) / 2, cy = (r.top + entre(sy, h)) / 2;
                float y = (suma / 4f - (completo ? 0 : 16)) * ky;
                float u = (datos[1][cy * fila[1] + cx * paso[1]] & 255) - 128;
                float v = (datos[2][cy * fila[2] + cx * paso[2]] & 255) - 128;
                pixeles[(y0 + oy) * LADO + x0 + ox] = 0xFF000000
                        | byteDe(y + rv * v) << 16 | byteDe(y - gu * u - gv * v) << 8 | byteDe(y + bu * u);
            }
        }
        Bitmap b = Bitmap.createBitmap(LADO, LADO, Bitmap.Config.ARGB_8888);
        b.setPixels(pixeles, 0, LADO, 0, 0, LADO, LADO);
        return b;
    }

    private static int entre(float v, int tope) { return Math.max(0, Math.min(tope - 1, (int) v)); }
    private static int byteDe(float v) { return Math.max(0, Math.min(255, Math.round(v))); }
}

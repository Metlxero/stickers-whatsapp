package io.github.metlxero.stickers;

import android.content.Context;
import android.media.AudioFormat;
import android.media.MediaCodec;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.net.Uri;
import android.util.Log;

import java.io.File;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.ShortBuffer;
import java.nio.file.Files;
import java.util.Arrays;

/** Recorta el sonido y lo guarda como Opus mono. WhatsApp rechazó los M4A que crea Android. */
final class Sonido {
    private static final long ESPERA_US = 10_000;
    /** Android 9 pierde el final si la entrada se corta justo en el límite: se le da un poco más y se descarta. */
    private static final long MARGEN_US = 500_000;

    private Sonido() {}

    static boolean tiene(Context c, Uri uri) {
        MediaExtractor e = new MediaExtractor();
        try {
            e.setDataSource(c, uri, null);
            return pista(e) >= 0;
        } catch (IOException | RuntimeException ex) {
            return false;
        } finally {
            e.release();
        }
    }

    static void guardar(Context c, Uri uri, int inicioMs, int finMs, File destino) throws IOException {
        int[] frecuencia = new int[1];
        short[] pcm = decodificar(c, uri, inicioMs * 1000L, finMs * 1000L, frecuencia);
        if (pcm.length == 0) throw new IOException("Ese fragmento no tiene sonido");
        nivelar(pcm);
        Files.write(destino.toPath(), Opus.archivo(pcm, frecuencia[0]));
    }

    private static int pista(MediaExtractor e) {
        for (int i = 0; i < e.getTrackCount(); i++) {
            String tipo = e.getTrackFormat(i).getString(MediaFormat.KEY_MIME);
            if (tipo != null && tipo.startsWith("audio/")) return i;
        }
        return -1;
    }

    private static short[] decodificar(Context c, Uri uri, long inicioUs, long finUs, int[] frecuencia) throws IOException {
        MediaExtractor e = new MediaExtractor();
        MediaCodec codec = null;
        try {
            e.setDataSource(c, uri, null);
            int pista = pista(e);
            if (pista < 0) throw new IOException("No tiene sonido");
            e.selectTrack(pista);
            MediaFormat formato = e.getTrackFormat(pista);
            e.seekTo(inicioUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC);
            codec = MediaCodec.createDecoderByType(formato.getString(MediaFormat.KEY_MIME));
            codec.configure(formato, null, null, 0);
            codec.start();
            int hz = formato.getInteger(MediaFormat.KEY_SAMPLE_RATE);
            int canales = formato.getInteger(MediaFormat.KEY_CHANNEL_COUNT);
            boolean flotante = false;
            short[] salida = null;
            int escritos = 0;
            int entradas = 0, salidas = 0;
            long primera = 0;
            boolean sinEntrada = false;
            MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
            while (true) {
                if (!sinEntrada) {
                    int i = codec.dequeueInputBuffer(ESPERA_US);
                    if (i >= 0) {
                        int n = e.readSampleData(codec.getInputBuffer(i), 0);
                        if (n < 0 || e.getSampleTime() > finUs + MARGEN_US) {
                            codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
                            sinEntrada = true;
                        } else {
                            if (entradas++ == 0) primera = e.getSampleTime();
                            codec.queueInputBuffer(i, 0, n, e.getSampleTime(), 0);
                            e.advance();
                        }
                    }
                }
                int o = codec.dequeueOutputBuffer(info, ESPERA_US);
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    MediaFormat f = codec.getOutputFormat();
                    hz = f.getInteger(MediaFormat.KEY_SAMPLE_RATE);
                    canales = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT);
                    flotante = f.containsKey(MediaFormat.KEY_PCM_ENCODING)
                            && f.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT;
                } else if (o >= 0) {
                    if (salida == null) salida = new short[(int) ((finUs - inicioUs) * hz / 1_000_000L)];
                    ByteBuffer b = codec.getOutputBuffer(o);
                    b.position(info.offset).limit(info.offset + info.size);
                    b.order(ByteOrder.nativeOrder());
                    int muestras = info.size / ((flotante ? 4 : 2) * canales);
                    int destino = (int) Math.round((info.presentationTimeUs - inicioUs) * (double) hz / 1e6);
                    ShortBuffer s = flotante ? null : b.asShortBuffer();
                    java.nio.FloatBuffer fl = flotante ? b.asFloatBuffer() : null;
                    for (int m = 0; m < muestras; m++) {
                        float suma = 0;
                        for (int k = 0; k < canales; k++) {
                            suma += flotante ? fl.get(m * canales + k) * 32767f : s.get(m * canales + k);
                        }
                        int en = destino + m;
                        if (en >= 0 && en < salida.length) {
                            salida[en] = (short) Math.max(-32768, Math.min(32767, Math.round(suma / canales)));
                            escritos = Math.max(escritos, en + 1);
                        }
                    }
                    codec.releaseOutputBuffer(o, false);
                    if (salidas++ == 0) Log.i("Stickers", "Sonido: entra desde " + primera + ", sale desde " + info.presentationTimeUs);
                    if ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0 || escritos == salida.length) break;
                }
            }
            Log.i("Stickers", "Sonido: " + entradas + " entradas, " + salidas + " salidas, última en " + info.presentationTimeUs
                    + ", " + escritos + " muestras de " + (salida == null ? 0 : salida.length));
            frecuencia[0] = hz;
            return salida == null ? new short[0] : Arrays.copyOf(salida, escritos);
        } catch (RuntimeException ex) {
            throw new IOException("No se pudo leer el sonido", ex);
        } finally {
            if (codec != null) codec.release();
            e.release();
        }
    }

    /** Sube los sonidos flojos, sin pasar del triple de su volumen. */
    private static void nivelar(short[] pcm) {
        int pico = 1;
        for (short v : pcm) pico = Math.max(pico, Math.abs((int) v));
        float ganancia = Math.min(3f, 29000f / pico);
        for (int i = 0; i < pcm.length; i++) pcm[i] = (short) Math.round(pcm[i] * ganancia);
    }
}

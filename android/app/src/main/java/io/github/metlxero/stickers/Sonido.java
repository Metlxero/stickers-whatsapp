package io.github.metlxero.stickers;

import android.content.Context;
import android.media.AudioFormat;
import android.media.MediaCodec;
import android.media.MediaCodecInfo;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.media.MediaMuxer;
import android.net.Uri;

import java.io.File;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.ShortBuffer;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;

/** Recorta el sonido y lo guarda como M4A mono, sin lista de edición, como pide WhatsApp. */
final class Sonido {
    private static final long ESPERA_US = 10_000;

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
        codificar(pcm, frecuencia[0], destino);
        quitarListaDeEdicion(destino);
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
            boolean sinEntrada = false;
            MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
            while (true) {
                if (!sinEntrada) {
                    int i = codec.dequeueInputBuffer(ESPERA_US);
                    if (i >= 0) {
                        int n = e.readSampleData(codec.getInputBuffer(i), 0);
                        if (n < 0 || e.getSampleTime() > finUs) {
                            codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
                            sinEntrada = true;
                        } else {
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
                    if ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) break;
                }
            }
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

    private static void codificar(short[] pcm, int hz, File destino) throws IOException {
        MediaFormat f = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, hz, 1);
        f.setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC);
        f.setInteger(MediaFormat.KEY_BIT_RATE, 64_000);
        f.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16_384);
        MediaCodec codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC);
        MediaMuxer mux = new MediaMuxer(destino.getPath(), MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4);
        try {
            codec.configure(f, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE);
            codec.start();
            int leidos = 0, pista = -1;
            boolean sinEntrada = false;
            MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
            while (true) {
                if (!sinEntrada) {
                    int i = codec.dequeueInputBuffer(ESPERA_US);
                    if (i >= 0) {
                        ShortBuffer b = codec.getInputBuffer(i).order(ByteOrder.nativeOrder()).asShortBuffer();
                        int n = Math.min(b.remaining(), pcm.length - leidos);
                        b.put(pcm, leidos, n);
                        long us = leidos * 1_000_000L / hz;
                        leidos += n;
                        sinEntrada = leidos == pcm.length;
                        codec.queueInputBuffer(i, 0, n * 2, us, sinEntrada ? MediaCodec.BUFFER_FLAG_END_OF_STREAM : 0);
                    }
                }
                int o = codec.dequeueOutputBuffer(info, ESPERA_US);
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    pista = mux.addTrack(codec.getOutputFormat());
                    mux.start();
                } else if (o >= 0) {
                    boolean config = (info.flags & MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0;
                    if (info.size > 0 && !config) mux.writeSampleData(pista, codec.getOutputBuffer(o), info);
                    codec.releaseOutputBuffer(o, false);
                    if ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) break;
                }
            }
            mux.stop();
        } catch (RuntimeException ex) {
            throw new IOException("No se pudo guardar el sonido", ex);
        } finally {
            codec.release();
            mux.release();
        }
    }

    /** WhatsApp rechaza los M4A con lista de edición: se marca como espacio libre, sin mover nada. */
    static void quitarListaDeEdicion(File archivo) throws IOException {
        try (RandomAccessFile f = new RandomAccessFile(archivo, "rw")) {
            recorrer(f, 0, f.length());
        }
    }

    private static void recorrer(RandomAccessFile f, long desde, long hasta) throws IOException {
        long p = desde;
        while (p + 8 <= hasta) {
            f.seek(p);
            long tam = f.readInt() & 0xFFFFFFFFL;
            byte[] nombre = new byte[4];
            f.readFully(nombre);
            String tipo = new String(nombre, StandardCharsets.US_ASCII);
            int cabecera = 8;
            if (tam == 1) {
                tam = f.readLong();
                cabecera = 16;
            } else if (tam == 0) {
                tam = hasta - p;
            }
            if (tam < cabecera) return;
            if (tipo.equals("edts")) {
                f.seek(p + 4);
                f.write("free".getBytes(StandardCharsets.US_ASCII));
            } else if (tipo.equals("moov") || tipo.equals("trak")) {
                recorrer(f, p + cabecera, Math.min(hasta, p + tam));
            }
            p += tam;
        }
    }
}

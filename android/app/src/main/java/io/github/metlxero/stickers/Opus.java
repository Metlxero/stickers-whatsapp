package io.github.metlxero.stickers;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;

/** Guarda sonido mono como Ogg Opus, el formato que recomienda WhatsApp para los stickers. */
final class Opus {
    static final int HZ = 48_000;
    private static final int BITS = 48_000, CUADRO = 960, PAQUETES_POR_PAGINA = 50, PUNTAS = 16, FASES = 512;
    private static final int[] CRC = new int[256];

    static {
        System.loadLibrary("webp_jni");
        for (int i = 0; i < 256; i++) {
            int r = i << 24;
            for (int k = 0; k < 8; k++) r = r < 0 ? r << 1 ^ 0x04C11DB7 : r << 1;
            CRC[i] = r;
        }
    }

    private Opus() {}

    private static native byte[] codificar(short[] pcm, int bitsPorSegundo);

    static byte[] archivo(short[] pcm, int hz) throws IOException {
        short[] a48 = a48k(pcm, hz);
        byte[] datos = codificar(a48, BITS);
        if (datos == null) throw new IOException("No se pudo guardar el sonido");
        ByteBuffer p = ByteBuffer.wrap(datos).order(ByteOrder.LITTLE_ENDIAN);
        int retardo = p.getShort() & 0xFFFF;
        long total = (long) a48.length + retardo;

        ByteArrayOutputStream ogg = new ByteArrayOutputStream(datos.length + 2048);
        byte[] cabeza = ByteBuffer.allocate(19).order(ByteOrder.LITTLE_ENDIAN).put("OpusHead".getBytes(StandardCharsets.US_ASCII))
                .put((byte) 1).put((byte) 1).putShort((short) retardo).putInt(HZ).putShort((short) 0).put((byte) 0).array();
        pagina(ogg, 2, 0, 0, new byte[]{19}, 1, cabeza, 19);
        byte[] autor = "libopus".getBytes(StandardCharsets.US_ASCII);
        byte[] notas = ByteBuffer.allocate(16 + autor.length).order(ByteOrder.LITTLE_ENDIAN)
                .put("OpusTags".getBytes(StandardCharsets.US_ASCII)).putInt(autor.length).put(autor).putInt(0).array();
        pagina(ogg, 0, 0, 1, new byte[]{(byte) notas.length}, 1, notas, notas.length);

        byte[] segmentos = new byte[255], cuerpo = new byte[255 * 255];
        int numero = 2, segs = 0, bytes = 0, enPagina = 0;
        long muestras = 0;
        while (p.hasRemaining()) {
            int tam = p.getShort() & 0xFFFF;
            for (int queda = tam; ; queda -= 255) {
                segmentos[segs++] = (byte) Math.min(255, queda);
                if (queda < 255) break;
            }
            p.get(cuerpo, bytes, tam);
            bytes += tam;
            muestras += CUADRO;
            enPagina++;
            boolean fin = !p.hasRemaining();
            int siguiente = fin ? 0 : (p.getShort(p.position()) & 0xFFFF) / 255 + 1;
            if (fin || enPagina == PAQUETES_POR_PAGINA || segs + siguiente > 255) {
                pagina(ogg, fin ? 4 : 0, fin ? total : muestras, numero++, segmentos, segs, cuerpo, bytes);
                segs = bytes = enPagina = 0;
            }
        }
        return ogg.toByteArray();
    }

    private static void pagina(ByteArrayOutputStream ogg, int marcas, long posicion, int numero,
                               byte[] segmentos, int segs, byte[] cuerpo, int bytes) {
        ByteBuffer b = ByteBuffer.allocate(27 + segs + bytes).order(ByteOrder.LITTLE_ENDIAN);
        b.put("OggS".getBytes(StandardCharsets.US_ASCII)).put((byte) 0).put((byte) marcas).putLong(posicion)
                .putInt(1).putInt(numero).putInt(0).put((byte) segs).put(segmentos, 0, segs).put(cuerpo, 0, bytes);
        int crc = 0;
        for (byte x : b.array()) crc = crc << 8 ^ CRC[crc >>> 24 ^ x & 255];
        b.putInt(22, crc);
        ogg.write(b.array(), 0, b.capacity());
    }

    /** Opus trabaja a 48 kHz. Filtro sinc con ventana de Hann, para no añadir ruidos. */
    static short[] a48k(short[] in, int hz) {
        if (hz == HZ) return in;
        double paso = (double) hz / HZ, corte = Math.min(1, 1 / paso);
        int lado = (int) Math.ceil(PUNTAS / corte), ancho = 2 * lado;
        float[][] tabla = new float[FASES][ancho];
        for (int f = 0; f < FASES; f++) {
            double suma = 0;
            for (int k = 0; k < ancho; k++) {
                double d = k - lado + 1 - (double) f / FASES, x = Math.PI * d * corte;
                double v = (Math.abs(x) < 1e-9 ? 1 : Math.sin(x) / x) * (0.5 + 0.5 * Math.cos(Math.PI * Math.max(-1, Math.min(1, d / lado))));
                tabla[f][k] = (float) v;
                suma += v;
            }
            for (int k = 0; k < ancho; k++) tabla[f][k] /= (float) suma;
        }
        short[] out = new short[(int) ((long) in.length * HZ / hz)];
        for (int i = 0; i < out.length; i++) {
            double pos = i * paso;
            int base = (int) pos, desde = base - lado + 1;
            float[] t = tabla[Math.min(FASES - 1, (int) ((pos - base) * FASES))];
            float suma = 0;
            for (int k = Math.max(0, -desde), hasta = Math.min(ancho, in.length - desde); k < hasta; k++) suma += t[k] * in[desde + k];
            out[i] = (short) Math.max(-32768, Math.min(32767, Math.round(suma)));
        }
        return out;
    }
}

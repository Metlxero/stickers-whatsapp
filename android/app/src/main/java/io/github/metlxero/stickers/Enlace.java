package io.github.metlxero.stickers;

import android.content.Context;
import android.content.SharedPreferences;
import android.util.Log;

import com.yausername.youtubedl_android.YoutubeDL;
import com.yausername.youtubedl_android.YoutubeDLException;
import com.yausername.youtubedl_android.YoutubeDLRequest;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import kotlin.Unit;

/** Descarga videos de TikTok con yt-dlp, el mismo programa que usa la versión de computadora. */
final class Enlace {
    interface Aviso { void en(String texto); }

    private static final String PUBLICACION = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/";
    private static final long UN_DIA = 24 * 60 * 60 * 1000L;
    private static final Pattern TIKTOK = Pattern.compile(
            "(?:https?://)?((?:[a-z0-9-]+\\.)*tiktok\\.com/[^\\s\"<>]+)", Pattern.CASE_INSENSITIVE);
    private static final String PROCESO = "enlace";

    private Enlace() {}

    /** El primer enlace de TikTok de un texto, o null. */
    static String en(CharSequence texto) {
        if (texto == null) return null;
        Matcher m = TIKTOK.matcher(texto);
        while (m.find()) {
            char antes = m.start() == 0 ? ' ' : texto.charAt(m.start() - 1);
            if (Character.isWhitespace(antes) || "(:«\"'".indexOf(antes) >= 0) return "https://" + m.group(1);
        }
        return null;
    }

    /** Tarda: hay que llamarlo fuera de la pantalla. Cada descarga borra la anterior. */
    static synchronized File descargar(Context contexto, String url, Aviso aviso) throws IOException {
        Context c = contexto.getApplicationContext();
        try {
            aviso.en("Preparando la descarga… La primera vez tarda un poco más.");
            YoutubeDL.getInstance().init(c);
            boolean reciente = actualizar(c, false);
            try {
                return intentar(c, url, aviso);
            } catch (YoutubeDLException e) {
                Log.w("Stickers", "yt-dlp no pudo", e);
                // TikTok cambia a menudo: una versión más nueva puede arreglarlo
                if (reciente || rechazado(e) || !actualizar(c, true)) throw e;
                return intentar(c, url, aviso);
            }
        } catch (YoutubeDLException e) {
            Log.w("Stickers", "No se descargó", e);
            String m = String.valueOf(e.getMessage());
            if (m.contains("resolve host") || m.contains("No address associated") || m.contains("Network is unreachable")
                    || m.contains("timed out")) throw new IOException("No hay conexión a internet. Inténtalo otra vez.", e);
            throw new IOException("TikTok no dejó descargar ese video. Guárdalo en el celular desde TikTok y ábrelo aquí.", e);
        } catch (YoutubeDL.CanceledException e) {
            throw new IOException("Descarga cancelada.", e);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IOException("Descarga cancelada.", e);
        }
    }

    static void cancelar() {
        new Thread(() -> YoutubeDL.getInstance().destroyProcessById(PROCESO)).start();
    }

    private static boolean rechazado(YoutubeDLException e) {
        String m = String.valueOf(e.getMessage());
        return m.contains("IP address is blocked") || m.contains("private") || m.contains("log in");
    }

    private static File intentar(Context c, String url, Aviso aviso)
            throws YoutubeDLException, InterruptedException, YoutubeDL.CanceledException, IOException {
        File carpeta = new File(c.getCacheDir(), "enlace");
        Files.createDirectories(carpeta.toPath());
        File[] viejos = carpeta.listFiles();
        if (viejos != null) for (File f : viejos) Files.deleteIfExists(f.toPath());
        aviso.en("Descargando el video…");
        YoutubeDLRequest r = new YoutubeDLRequest(url)
                .addOption("--no-playlist")
                .addOption("--no-warnings")
                .addOption("--max-filesize", "100M")
                .addOption("--socket-timeout", "20")
                .addOption("-f", "b")   // un solo archivo, con imagen y sonido
                .addOption("-S", "vcodec:h264,res:1280")   // lo que cualquier celular sabe leer
                .addOption("-o", new File(carpeta, "video.%(ext)s").getPath());
        YoutubeDL.getInstance().execute(r, PROCESO, (parte, faltan, linea) -> {
            if (parte > 0) aviso.en("Descargando el video… " + Math.round(parte) + " %");
            return Unit.INSTANCE;
        });
        File[] nuevos = carpeta.listFiles((d, n) -> !n.endsWith(".part") && !n.endsWith(".ytdl"));
        if (nuevos == null || nuevos.length == 0) throw new IOException("Ese video pesa demasiado o no se puede descargar.");
        return nuevos[0];
    }

    /**
     * Pone la última versión de yt-dlp, como mucho una vez al día, y comprueba su huella oficial.
     * Devuelve true si la que hay es la última.
     */
    private static boolean actualizar(Context c, boolean yaMismo) {
        SharedPreferences p = c.getSharedPreferences("enlace", Context.MODE_PRIVATE);
        long hace = System.currentTimeMillis() - p.getLong("revisado", 0);
        if (!yaMismo && hace >= 0 && hace < UN_DIA) return false;
        File actual = new File(c.getNoBackupFilesDir(),
                YoutubeDL.baseName + "/" + YoutubeDL.ytdlpDirName + "/" + YoutubeDL.ytdlpBin);
        try {
            String huella = null;
            for (String linea : new String(bajar(PUBLICACION + "SHA2-256SUMS"), StandardCharsets.US_ASCII).split("\n")) {
                String[] partes = linea.trim().split("\\s+");
                if (partes.length == 2 && partes[1].equals("yt-dlp")) huella = partes[0];
            }
            if (huella == null) throw new IOException("No está la huella de yt-dlp");
            if (!huella.equalsIgnoreCase(huellaDe(Files.readAllBytes(actual.toPath())))) {
                byte[] nuevo = bajar(PUBLICACION + "yt-dlp");
                if (!huella.equalsIgnoreCase(huellaDe(nuevo))) throw new IOException("yt-dlp llegó dañado");
                File temporal = new File(actual.getPath() + ".nuevo");
                Files.write(temporal.toPath(), nuevo);
                Files.move(temporal.toPath(), actual.toPath(), StandardCopyOption.REPLACE_EXISTING);
            }
            p.edit().putLong("revisado", System.currentTimeMillis()).apply();
            return true;
        } catch (IOException e) {
            Log.w("Stickers", "yt-dlp se queda como está", e);
            return false;
        }
    }

    private static byte[] bajar(String direccion) throws IOException {
        HttpURLConnection h = (HttpURLConnection) new URL(direccion).openConnection();
        h.setConnectTimeout(10_000);
        h.setReadTimeout(20_000);
        try (InputStream in = h.getInputStream()) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            copiar(in, out);
            return out.toByteArray();
        } finally {
            h.disconnect();
        }
    }

    private static void copiar(InputStream in, OutputStream out) throws IOException {
        byte[] b = new byte[16_384];
        for (int n; (n = in.read(b)) > 0; ) out.write(b, 0, n);
    }

    private static String huellaDe(byte[] datos) throws IOException {
        try {
            StringBuilder s = new StringBuilder();
            for (byte b : MessageDigest.getInstance("SHA-256").digest(datos)) s.append(String.format("%02x", b));
            return s.toString();
        } catch (NoSuchAlgorithmException e) {
            throw new IOException(e);
        }
    }
}

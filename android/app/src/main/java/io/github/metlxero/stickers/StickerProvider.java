package io.github.metlxero.stickers;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.res.AssetFileDescriptor;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;

import java.io.FileNotFoundException;
import java.util.Collections;
import java.util.List;

/** Entrega los paquetes a WhatsApp con el formato de github.com/WhatsApp/stickers. */
public final class StickerProvider extends ContentProvider {
    static final String AUTORIDAD = "io.github.metlxero.stickers.provider";

    @Override public boolean onCreate() { return true; }

    @Override
    public Cursor query(Uri uri, String[] projection, String selection, String[] args, String order) {
        List<String> ruta = uri.getPathSegments();
        if (ruta.size() == 1 && ruta.get(0).equals("metadata")) return paquetes(Paquete.todos(getContext()));
        if (ruta.size() == 2 && ruta.get(0).equals("metadata")) return paquetes(Collections.singletonList(Paquete.abrir(getContext(), ruta.get(1))));
        if (ruta.size() == 2 && ruta.get(0).equals("stickers")) return stickers(ruta.get(1));
        throw new IllegalArgumentException("Dirección desconocida: " + uri);
    }

    private Cursor paquetes(List<Paquete> lista) {
        MatrixCursor c = new MatrixCursor(new String[]{
                "sticker_pack_identifier", "sticker_pack_name", "sticker_pack_publisher", "sticker_pack_icon",
                "android_play_store_link", "ios_app_download_link", "sticker_pack_publisher_email",
                "sticker_pack_publisher_website", "sticker_pack_privacy_policy_website",
                "sticker_pack_license_agreement_website", "image_data_version",
                "whatsapp_will_not_cache_stickers", "animated_sticker_pack"});
        for (Paquete p : lista) {
            if (p.stickers.size() < Paquete.MINIMO) continue;
            c.addRow(new Object[]{p.id, p.nombre(), "Stickers", Paquete.ICONO, "", "", "", "", "", "",
                    String.valueOf(p.version), 0, p.animado() ? 1 : 0});
        }
        return c;
    }

    private Cursor stickers(String id) {
        MatrixCursor c = new MatrixCursor(new String[]{
                "sticker_file_name", "sticker_emoji", "sticker_accessibility_text", "sticker_sound_file_name"});
        for (Paquete.Sticker s : Paquete.abrir(getContext(), id).stickers) {
            c.addRow(new Object[]{s.imagen, s.sonido == null ? "🙂" : "🔊", "", s.sonido});
        }
        return c;
    }

    @Override
    public AssetFileDescriptor openAssetFile(Uri uri, String mode) throws FileNotFoundException {
        List<String> ruta = uri.getPathSegments();
        if (!"r".equals(mode) || ruta.size() != 3 || !ruta.get(0).equals("stickers_asset")) {
            throw new FileNotFoundException(uri.toString());
        }
        Paquete p = Paquete.abrir(getContext(), ruta.get(1));
        if (!p.contiene(ruta.get(2))) throw new FileNotFoundException(uri.toString());
        ParcelFileDescriptor f = ParcelFileDescriptor.open(p.archivo(ruta.get(2)), ParcelFileDescriptor.MODE_READ_ONLY);
        return new AssetFileDescriptor(f, 0, f.getStatSize());
    }

    @Override
    public String getType(Uri uri) {
        List<String> ruta = uri.getPathSegments();
        String ultimo = uri.getLastPathSegment() == null ? "" : uri.getLastPathSegment();
        if (ruta.size() == 3) {
            return ultimo.endsWith(".webp") ? "image/webp" : ultimo.endsWith(".opus") ? "audio/ogg" : ultimo.endsWith(".m4a") ? "audio/mp4" : "image/png";
        }
        String clase = ruta.size() == 2 && ruta.get(0).equals("metadata") ? "item" : "dir";
        return "vnd.android.cursor." + clase + "/vnd." + AUTORIDAD + "." + (ruta.isEmpty() ? "" : ruta.get(0));
    }

    @Override public Uri insert(Uri uri, ContentValues v) { throw new UnsupportedOperationException(); }
    @Override public int delete(Uri uri, String s, String[] a) { throw new UnsupportedOperationException(); }
    @Override public int update(Uri uri, ContentValues v, String s, String[] a) { throw new UnsupportedOperationException(); }
}

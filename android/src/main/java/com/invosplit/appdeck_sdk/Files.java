package com.invosplit.appdeck_sdk;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;

/** Small files that are never left half written. */
final class Files {
    private Files() {}

    static byte[] read(File file) throws IOException {
        byte[] out = new byte[(int) file.length()];
        try (FileInputStream in = new FileInputStream(file)) {
            int at = 0;
            int n;
            while (at < out.length && (n = in.read(out, at, out.length - at)) > 0) at += n;
        }
        return out;
    }

    static void write(File file, byte[] data) throws IOException {
        File next = new File(file.getPath() + ".new");
        try (FileOutputStream out = new FileOutputStream(next)) {
            out.write(data);
            out.getFD().sync();
        }
        if (!next.renameTo(file)) throw new IOException("Couldn't save " + file.getName());
    }
}

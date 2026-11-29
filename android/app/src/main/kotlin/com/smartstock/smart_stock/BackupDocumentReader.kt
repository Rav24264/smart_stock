package com.smartstock.smart_stock

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream

internal class BackupDocumentException(val code: String) : IOException(code)

internal object BackupDocumentReader {
    const val MAX_BYTES = 20 * 1024 * 1024
    const val TIMEOUT_MS = 45_000L

    fun read(input: InputStream, limit: Int = MAX_BYTES, cancelled: () -> Boolean = { false }): ByteArray {
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        while (true) {
            if (cancelled()) throw BackupDocumentException("DOCUMENT_CANCELLED")
            val count = input.read(buffer)
            if (count < 0) break
            if (count > limit - output.size()) throw BackupDocumentException("DOCUMENT_TOO_LARGE")
            output.write(buffer, 0, count)
        }
        if (output.size() == 0) throw BackupDocumentException("DOCUMENT_EMPTY")
        return output.toByteArray()
    }
}

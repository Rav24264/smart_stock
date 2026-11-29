package com.smartstock.smart_stock

import java.io.ByteArrayInputStream
import java.io.InputStream
import org.junit.Assert.*
import org.junit.Test

class BackupDocumentReaderTest {
    @Test fun preservesUtf8AndChecksumEnvelopeBytes() {
        val bytes="{\"payload\":\"نسخة صلاحية\",\"sha256\":\"example\"}".toByteArray(Charsets.UTF_8)
        assertArrayEquals(bytes,BackupDocumentReader.read(ByteArrayInputStream(bytes)))
    }

    @Test fun emptyFilesAreAnExplicitFailure() {
        val error=assertThrows(BackupDocumentException::class.java) {
            BackupDocumentReader.read(ByteArrayInputStream(byteArrayOf()))
        }
        assertEquals("DOCUMENT_EMPTY",error.code)
    }

    @Test fun acceptsTheExactSizeLimit() {
        val bytes=ByteArray(16) {it.toByte()}
        assertArrayEquals(bytes,BackupDocumentReader.read(ByteArrayInputStream(bytes),limit=16))
    }

    @Test fun rejectsOversizedFilesWithoutReturningTruncatedData() {
        val error=assertThrows(BackupDocumentException::class.java) {
            BackupDocumentReader.read(ByteArrayInputStream(ByteArray(17)),limit=16)
        }
        assertEquals("DOCUMENT_TOO_LARGE",error.code)
    }

    @Test fun cancellationBeforeOpeningDoesNotRead() {
        val input=object:InputStream() { override fun read():Int = throw AssertionError("must not read") }
        val error=assertThrows(BackupDocumentException::class.java) {
            BackupDocumentReader.read(input,cancelled={true})
        }
        assertEquals("DOCUMENT_CANCELLED",error.code)
    }

    @Test fun cancellationBetweenChunksNeverReturnsPartialBackup() {
        var cancelled=false
        val input=object:InputStream() {
            override fun read():Int = throw AssertionError("buffered read required")
            override fun read(buffer:ByteArray,offset:Int,length:Int):Int {
                buffer[offset]=1
                cancelled=true
                return 1
            }
        }
        val error=assertThrows(BackupDocumentException::class.java) {
            BackupDocumentReader.read(input,cancelled={cancelled})
        }
        assertEquals("DOCUMENT_CANCELLED",error.code)
    }
}

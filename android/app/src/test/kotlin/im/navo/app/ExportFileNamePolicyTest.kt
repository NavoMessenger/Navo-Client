package im.navo.app

import org.junit.Assert.assertEquals
import org.junit.Test

class ExportFileNamePolicyTest {
    @Test fun preservesOriginalUnicodeAndNumericNames() {
        for (name in listOf("项目 报价📄.pdf", "20261101_105512_123456.pdf")) {
            assertEquals(name, ExportFileNamePolicy.availableName(name, emptySet()))
        }
    }
    @Test fun numbersRepeatedSavesWithoutReplacingExistingEntries() {
        assertEquals("报告 (2).pdf", ExportFileNamePolicy.availableName("报告.pdf",
            setOf("报告.pdf", "报告 (1).pdf")))
    }
    @Test fun preservesCompoundExtensionAndHandlesExtensionlessFiles() {
        assertEquals("包 (1).tar.gz", ExportFileNamePolicy.availableName("包.tar.gz", setOf("包.tar.gz")))
        assertEquals("README (1)", ExportFileNamePolicy.availableName("README", setOf("README")))
    }
}

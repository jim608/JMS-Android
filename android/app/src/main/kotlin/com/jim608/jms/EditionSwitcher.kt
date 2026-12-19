package com.jim608.jms

/** The caller cannot specify a package, activity, URI or payload. */
internal class EditionSwitcher(
    private val signingCertificates: (String) -> Set<String>?,
    private val launch: (String) -> Boolean,
) {
    fun openOtherEdition(caller: String, arguments: Any?): String {
        if (arguments != null) return "unavailable"
        val target = when (caller) {
            "com.jim608.jms" -> "com.jim608.jms.early"
            "com.jim608.jms.early" -> "com.jim608.jms"
            else -> return "unavailable"
        }
        return try {
            val installed = signingCertificates(target) ?: return "missing"
            val own = signingCertificates(caller) ?: return "unavailable"
            if (own.isEmpty() || own.any { it.isBlank() } || own != installed) return "untrusted"
            if (launch(target)) "opened" else "unavailable"
        } catch (_: RuntimeException) {
            // The target may have changed or become unavailable after lookup.
            "unavailable"
        }
    }
}

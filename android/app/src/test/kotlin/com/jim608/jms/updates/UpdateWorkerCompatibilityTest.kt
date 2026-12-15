package com.jim608.jms.updates

import android.content.Context
import androidx.work.WorkerParameters
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.lang.reflect.Modifier

class UpdateWorkerCompatibilityTest {
    @Test
    fun persistedAndNewWorkerNamesResolveToTheCurrentImplementation() {
        // WorkManager restores the worker by the fully qualified name saved with each request.
        val current = AndroidUpdateWorker::class.java
        assertEquals("com.jim608.jms.updates.AndroidUpdateWorker", current.name)
        for (name in listOf("nl.jknaapen.fladder.updates.AndroidUpdateWorker", current.name)) {
            val worker = Class.forName(name, false, current.classLoader)
            assertTrue(current.isAssignableFrom(worker))
            val constructor = worker.getConstructor(Context::class.java, WorkerParameters::class.java)
            assertTrue(Modifier.isPublic(constructor.modifiers))
        }
    }
}

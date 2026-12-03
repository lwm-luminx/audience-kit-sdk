package com.audiencekit.android

import android.app.Activity
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import com.google.android.gms.tasks.OnCanceledListener
import com.google.android.gms.tasks.OnFailureListener
import com.google.android.gms.tasks.OnSuccessListener
import com.google.android.gms.tasks.Task
import com.google.android.play.core.integrity.IntegrityManager
import com.google.android.play.core.integrity.IntegrityServiceException
import com.google.android.play.core.integrity.IntegrityTokenRequest
import com.google.android.play.core.integrity.IntegrityTokenResponse
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.io.IOException
import java.util.concurrent.Executor

@RunWith(RobolectricTestRunner::class)
public class PlayIntegrityAttestorTest {
    private lateinit var context: Context

    @Before
    public fun setUp() {
        context = ApplicationProvider.getApplicationContext()
    }

    @Test
    public fun defaultLazyManagerCreatesIntegrityManagerInstance() {
        val attestor = PlayIntegrityAttestor(context)
        val delegateField = PlayIntegrityAttestor::class.java.getDeclaredField("manager\$delegate").apply {
            isAccessible = true
        }
        val lazyManager = delegateField.get(attestor) as Lazy<*>
        assertNotNull(lazyManager.value)
    }

    @Test
    public fun attestBuildsRequestWithoutAndWithCloudProjectNumberAndReturnsAttestation() = runTest {
        var capturedRequest: IntegrityTokenRequest? = null
        val fakeManager = IntegrityManager { request ->
            capturedRequest = request
            ImmediateTask.succeeded(fakeTokenResponse("integrity.jwt.token.1"))
        }

        val withoutProject = PlayIntegrityAttestor(context).withManager(fakeManager)
        val first = withoutProject.attest("challenge-nonce-alpha")
        assertEquals("challenge-nonce-alpha", capturedRequest?.nonce())
        assertNull(capturedRequest?.cloudProjectNumber())
        assertEquals("android", first.platform)
        assertEquals("challenge-nonce-alpha", first.challenge)
        assertEquals(context.packageName, first.packageName)
        assertEquals("integrity.jwt.token.1", first.token)

        val withProject = PlayIntegrityAttestor(context, cloudProjectNumber = 4242424242L).withManager(fakeManager)
        val second = withProject.attest("challenge-nonce-beta")
        assertEquals("challenge-nonce-beta", capturedRequest?.nonce())
        assertEquals(4242424242L, capturedRequest?.cloudProjectNumber())
        assertEquals("integrity.jwt.token.1", second.token)
    }

    @Test
    public fun attestPropagatesTaskFailureAndTaskCancellation() = runTest {
        val serviceError = newIntegrityServiceException(-3, IOException("offline"))
        val failingAttestor = PlayIntegrityAttestor(context).withManager {
            ImmediateTask.failed(serviceError)
        }
        val thrown = assertThrows(IntegrityServiceException::class.java) {
            kotlinx.coroutines.runBlocking {
                failingAttestor.attest("nonce-fail")
            }
        }
        assertSame(serviceError, thrown)

        val canceledAttestor = PlayIntegrityAttestor(context).withManager {
            ImmediateTask.canceled()
        }
        assertThrows(CancellationException::class.java) {
            kotlinx.coroutines.runBlocking {
                canceledAttestor.attest("nonce-cancel")
            }
        }
    }

    @Test
    public fun failureReasonMapsAll18KnownCodesUnknownCodesAndGenericThrowables() {
        val attestor = PlayIntegrityAttestor(context)

        val expected = mapOf(
            -1 to "pi_api_not_available",
            -2 to "pi_play_store_not_found",
            -3 to "pi_network_error",
            -4 to "pi_play_store_account_not_found",
            -5 to "pi_app_not_installed",
            -6 to "pi_play_services_not_found",
            -7 to "pi_app_uid_mismatch",
            -8 to "pi_too_many_requests",
            -9 to "pi_cannot_bind_to_service",
            -10 to "pi_nonce_too_short",
            -11 to "pi_nonce_too_long",
            -12 to "pi_google_server_unavailable",
            -13 to "pi_nonce_is_not_base64",
            -14 to "pi_play_store_version_outdated",
            -15 to "pi_play_services_version_outdated",
            -16 to "pi_cloud_project_number_is_invalid",
            -18 to "pi_client_transient_error",
            -100 to "pi_internal_error",
        )
        assertEquals(18, expected.size)
        for ((code, reason) in expected) {
            assertEquals(reason, attestor.failureReason(newIntegrityServiceException(code)))
        }

        // Unknown Play Integrity negative code formats as pi_error_<positive>.
        assertEquals("pi_error_17", attestor.failureReason(newIntegrityServiceException(-17)))
        assertEquals("pi_error_999", attestor.failureReason(newIntegrityServiceException(-999)))

        // Non-IntegrityServiceException maps to attest_failed.
        assertEquals("attest_failed", attestor.failureReason(IOException("timeout")))
        assertEquals("attest_failed", attestor.failureReason(IllegalStateException("unexpected")))
    }

    private fun PlayIntegrityAttestor.withManager(manager: IntegrityManager): PlayIntegrityAttestor = apply {
        PlayIntegrityAttestor::class.java.getDeclaredField("manager\$delegate").apply {
            isAccessible = true
            set(this@withManager, lazyOf(manager))
        }
    }

    private fun newIntegrityServiceException(code: Int, cause: Throwable? = null): IntegrityServiceException {
        val ctor = IntegrityServiceException::class.java.getDeclaredConstructor(
            Int::class.javaPrimitiveType,
            Throwable::class.java,
        )
        ctor.isAccessible = true
        return ctor.newInstance(code, cause)
    }

    private fun fakeTokenResponse(tokenValue: String): IntegrityTokenResponse = object : IntegrityTokenResponse() {
        override fun token(): String = tokenValue
        override fun showDialog(activity: Activity, type: Int): Task<Int> =
            throw UnsupportedOperationException()
    }

    private class ImmediateTask<T> private constructor(
        private val value: T?,
        private val error: Exception?,
        private val canceled: Boolean,
    ) : Task<T>() {
        override fun isComplete(): Boolean = true
        override fun isSuccessful(): Boolean = error == null && !canceled
        override fun isCanceled(): Boolean = canceled
        override fun getException(): Exception? = error

        override fun getResult(): T {
            error?.let { throw RuntimeException(it) }
            @Suppress("UNCHECKED_CAST")
            return value as T
        }

        override fun <X : Throwable?> getResult(exceptionType: Class<X>): T {
            if (error != null && exceptionType.isInstance(error)) {
                @Suppress("UNCHECKED_CAST")
                throw (error as X)!!
            }
            return getResult()
        }

        override fun addOnSuccessListener(listener: OnSuccessListener<in T>): Task<T> = apply {
            if (isSuccessful) {
                @Suppress("UNCHECKED_CAST")
                listener.onSuccess(value as T)
            }
        }

        override fun addOnSuccessListener(executor: Executor, listener: OnSuccessListener<in T>): Task<T> =
            addOnSuccessListener(listener)

        override fun addOnSuccessListener(activity: Activity, listener: OnSuccessListener<in T>): Task<T> =
            addOnSuccessListener(listener)

        override fun addOnFailureListener(listener: OnFailureListener): Task<T> = apply {
            if (error != null) {
                listener.onFailure(error)
            }
        }

        override fun addOnFailureListener(executor: Executor, listener: OnFailureListener): Task<T> =
            addOnFailureListener(listener)

        override fun addOnFailureListener(activity: Activity, listener: OnFailureListener): Task<T> =
            addOnFailureListener(listener)

        override fun addOnCanceledListener(listener: OnCanceledListener): Task<T> = apply {
            if (canceled) {
                listener.onCanceled()
            }
        }

        companion object {
            fun <T> succeeded(value: T): ImmediateTask<T> = ImmediateTask(value, null, false)
            fun <T> failed(error: Exception): ImmediateTask<T> = ImmediateTask(null, error, false)
            fun <T> canceled(): ImmediateTask<T> = ImmediateTask(null, null, true)
        }
    }
}

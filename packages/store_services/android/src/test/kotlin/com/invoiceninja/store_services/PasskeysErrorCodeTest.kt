package com.invoiceninja.store_services

import androidx.credentials.exceptions.CreateCredentialCancellationException
import androidx.credentials.exceptions.CreateCredentialNoCreateOptionException
import androidx.credentials.exceptions.CreateCredentialProviderConfigurationException
import androidx.credentials.exceptions.CreateCredentialUnknownException
import androidx.credentials.exceptions.CreateCredentialUnsupportedException
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.GetCredentialProviderConfigurationException
import androidx.credentials.exceptions.GetCredentialUnknownException
import androidx.credentials.exceptions.GetCredentialUnsupportedException
import androidx.credentials.exceptions.NoCredentialException
import androidx.credentials.exceptions.domerrors.AbortError
import androidx.credentials.exceptions.domerrors.InvalidStateError
import androidx.credentials.exceptions.domerrors.NotAllowedError
import androidx.credentials.exceptions.domerrors.SecurityError
import androidx.credentials.exceptions.publickeycredential.CreatePublicKeyCredentialDomException
import androidx.credentials.exceptions.publickeycredential.GetPublicKeyCredentialDomException
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * What a failed passkey ceremony tells Dart (docs/passkeys.md): the code
 * decides whether the user sees "cancelled" (nothing), "not set up for this
 * server", "already registered" or a failure, and whether a lockout strike is
 * spent. Credential Manager and Play Services report some outcomes only in
 * words, so the words are pinned here too.
 */
class PasskeysErrorCodeTest {
  private val codeForGet: (androidx.credentials.exceptions.GetCredentialException) -> String =
      PasskeysPlugin.Companion::codeFor
  private val codeForCreate: (androidx.credentials.exceptions.CreateCredentialException) -> String =
      PasskeysPlugin.Companion::codeFor

  @Test
  fun signingIn() {
    assertEquals("cancelled", codeForGet(GetCredentialCancellationException("x")))
    assertEquals("no-credentials", codeForGet(NoCredentialException("x")))
    assertEquals("unsupported", codeForGet(GetCredentialUnsupportedException("x")))
    assertEquals("unsupported", codeForGet(GetCredentialProviderConfigurationException("x")))
    assertEquals("cancelled", codeForGet(GetPublicKeyCredentialDomException(NotAllowedError(), "x")))
    assertEquals("not-associated", codeForGet(GetPublicKeyCredentialDomException(SecurityError(), "x")))
    assertEquals("failed", codeForGet(GetPublicKeyCredentialDomException(AbortError(), "x")))
    assertEquals("failed", codeForGet(GetCredentialUnknownException("x")))
    assertEquals("failed", codeForGet(GetCredentialUnknownException(null)))
    // No synced Google account can decrypt it: in words only.
    assertEquals("unsupported", codeForGet(GetCredentialUnknownException("Failed to decrypt credential.")))
  }

  @Test
  fun registering() {
    assertEquals("cancelled", codeForCreate(CreateCredentialCancellationException("x")))
    assertEquals("unsupported", codeForCreate(CreateCredentialUnsupportedException("x")))
    assertEquals("unsupported", codeForCreate(CreateCredentialProviderConfigurationException("x")))
    assertEquals("unsupported", codeForCreate(CreateCredentialNoCreateOptionException("x")))
    assertEquals(
        "already-registered",
        codeForCreate(CreatePublicKeyCredentialDomException(InvalidStateError(), "x")))
    assertEquals("cancelled", codeForCreate(CreatePublicKeyCredentialDomException(NotAllowedError(), "x")))
    assertEquals("not-associated", codeForCreate(CreatePublicKeyCredentialDomException(SecurityError(), "x")))
    assertEquals("failed", codeForCreate(CreatePublicKeyCredentialDomException(AbortError(), "x")))
    assertEquals("failed", codeForCreate(CreateCredentialUnknownException(null)))
    // In words only.
    assertEquals(
        "already-registered",
        codeForCreate(CreateCredentialUnknownException("One of the Excluded Credentials exists")))
    assertEquals("cancelled", codeForCreate(CreateCredentialUnknownException("Unable to create key during registration")))
    assertEquals("unsupported", codeForCreate(CreateCredentialUnknownException("User is unable to create passkeys.")))
    assertEquals("unsupported", codeForCreate(CreateCredentialUnknownException("Unable to get sync account.")))
  }
}

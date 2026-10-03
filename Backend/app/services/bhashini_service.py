# ============================================================
# KALASETU - BHASHINI MULTILINGUAL & SPEECH SERVICE
# ============================================================
#
# Real BHASHINI integration for:
#   1. ASR  - Speech to Text
#   2. NMT  - Machine Translation
#   3. TTS  - Text to Speech
#
# Authentication:
#   BHASHINI_USER_ID             -> User/Integrator ID
#   BHASHINI_API_KEY             -> UDYAT / ULCA API key
#   BHASHINI_INFERENCE_API_KEY   -> Inference API key
#
# IMPORTANT:
#   - BHASHINI_PIPELINE_ID is NOT required by this implementation.
#   - The inference API uses the Inference API Key in the
#     Authorization header.
#   - All BHASHINI calls happen from the backend.
#   - Secrets are never returned to the client or logged.
# ============================================================

import base64
import json
import os
import urllib.error
import urllib.request
from typing import Optional


# ============================================================
# CONFIGURATION
# ============================================================

BHASHINI_INFERENCE_URL = (
    "https://dhruva-api.bhashini.gov.in/services/inference/pipeline"
)


# These are BHASHINI service IDs, NOT API keys and NOT pipeline IDs.
#
# The ASR service below is the multilingual Indo-Aryan Conformer
# service documented by BHASHINI.
#
# The translation service is the IndicTrans service shown in the
# current BHASHINI quick-start documentation.
#
# If BHASHINI changes these service IDs in the future, they can
# be overridden through environment variables without changing code.

DEFAULT_ASR_SERVICE_ID = (
    "ai4bharat/conformer-multilingual-indo_aryan-gpu--t4"
)

DEFAULT_TRANSLATION_SERVICE_ID = (
    "ai4bharat/indictrans-v2-all-gpu--t4"
)

DEFAULT_TTS_SERVICE_ID = (
    "ai4bharat/indic-tts-coqui-indo_aryan-gpu--t4"
)

# NOTE: this default has not been verified against a live BHASHINI catalogue
# response (no credentials are available in this environment to confirm
# it). Override it with BHASHINI_LANG_DETECTION_SERVICE_ID if BHASHINI
# rejects it or the account's catalogue uses a different service ID.
DEFAULT_LANG_DETECTION_SERVICE_ID = (
    "bhashini/audio-lang-detection"
)


# ============================================================
# CREDENTIALS
# ============================================================

def _get_bhashini_credentials() -> dict:
    """
    Read BHASHINI credentials from environment variables.

    BHASHINI_API_KEY is kept because it is the UDYAT/ULCA key and
    can be used later for discovery/configuration calls.

    Actual inference requests use BHASHINI_INFERENCE_API_KEY.
    """

    return {
        "user_id": os.getenv("BHASHINI_USER_ID", "").strip(),
        "api_key": os.getenv("BHASHINI_API_KEY", "").strip(),
        "inference_api_key": os.getenv(
            "BHASHINI_INFERENCE_API_KEY", ""
        ).strip(),
    }


def _get_service_ids() -> dict:
    """
    Get BHASHINI model/service IDs.

    Pipeline ID is intentionally NOT used here.
    """

    return {
        "asr": os.getenv(
            "BHASHINI_ASR_SERVICE_ID",
            DEFAULT_ASR_SERVICE_ID,
        ).strip(),

        "translation": os.getenv(
            "BHASHINI_TRANSLATION_SERVICE_ID",
            DEFAULT_TRANSLATION_SERVICE_ID,
        ).strip(),

        "lang_detection": os.getenv(
            "BHASHINI_LANG_DETECTION_SERVICE_ID",
            DEFAULT_LANG_DETECTION_SERVICE_ID,
        ).strip(),

        "tts": os.getenv(
            "BHASHINI_TTS_SERVICE_ID",
            DEFAULT_TTS_SERVICE_ID,
        ).strip(),
    }


def _credentials_configured() -> bool:
    """
    Check whether the credential required for live inference exists.

    The inference API key is the credential actually required for
    ASR / translation / TTS compute calls.
    """

    credentials = _get_bhashini_credentials()

    return bool(credentials["inference_api_key"])


# ============================================================
# GENERIC BHASHINI INFERENCE REQUEST
# ============================================================

def _call_bhashini(
    payload: dict,
    timeout: int = 30,
) -> tuple[Optional[dict], Optional[str]]:
    """
    Send a request to the BHASHINI inference endpoint.

    Returns:
        (response_json, None) on success
        (None, error_message) on failure

    IMPORTANT:
        Never logs API keys or audio content.
    """

    credentials = _get_bhashini_credentials()
    inference_api_key = credentials["inference_api_key"]

    if not inference_api_key:
        return None, "BHASHINI_INFERENCE_API_KEY is not configured."

    try:
        request_body = json.dumps(payload).encode("utf-8")

        request = urllib.request.Request(
            BHASHINI_INFERENCE_URL,
            data=request_body,
            headers={
                "Content-Type": "application/json",
                "Accept": "*/*",

                # Current BHASHINI documentation specifies the
                # raw inference API key here.
                # Do NOT add "Bearer ".
                "Authorization": inference_api_key,
            },
            method="POST",
        )

        with urllib.request.urlopen(
            request,
            timeout=timeout,
        ) as response:

            response_body = response.read().decode("utf-8")

            if not response_body:
                return None, "BHASHINI returned an empty response."

            try:
                response_json = json.loads(response_body)
            except json.JSONDecodeError:
                return None, "BHASHINI returned an invalid JSON response."

            return response_json, None

    except urllib.error.HTTPError as e:
        # Read the server response for useful diagnostics,
        # but NEVER include the API key in the log.
        try:
            error_body = e.read().decode("utf-8")
        except Exception:
            error_body = ""

        if e.code == 401:
            message = (
                "BHASHINI authentication failed (401). "
                "Check BHASHINI_INFERENCE_API_KEY."
            )

        elif e.code == 403:
            message = (
                "BHASHINI rejected the request (403). "
                "The inference key may not have permission for "
                "the requested service."
            )

        elif e.code == 400:
            message = (
                "BHASHINI rejected the request (400). "
                "Check language codes, audio format, and service ID."
            )

        elif e.code == 429:
            message = (
                "BHASHINI rate limit reached (429). "
                "Please wait and try again."
            )

        else:
            message = (
                f"BHASHINI HTTP error {e.code}."
            )

        # Log only a small server-side diagnostic.
        # Do not print request data, credentials or audio.
        print(
            f"[KalaSetu Bhashini] {message}"
            + (
                f" Server response: {error_body[:300]}"
                if error_body
                else ""
            )
        )

        return None, message

    except urllib.error.URLError as e:
        print(
            f"[KalaSetu Bhashini] Network error: {e.reason}"
        )

        return None, (
            "Unable to reach the BHASHINI service. "
            "Please check the server's internet connection."
        )

    except TimeoutError:
        print("[KalaSetu Bhashini] Request timed out.")

        return None, (
            "BHASHINI request timed out. Please try again."
        )

    except Exception as e:
        print(
            f"[KalaSetu Bhashini] Unexpected API error: "
            f"{type(e).__name__}"
        )

        return None, (
            "Unexpected error while communicating with BHASHINI."
        )


# ============================================================
# 0. AUDIO LANGUAGE DETECTION
# ============================================================

def detect_language(audio_base64: str) -> dict:
    """
    Detect the primary spoken language in the given audio using BHASHINI's
    audio language detection service, so the artisan never has to manually
    select a language before speaking.

    Returns:
        {"status": "success", "source": "bhashini_live", "language": "<code>", "confidence": <float|None>}
    On failure:
        {"status": "error", "error": "...", "message": "...", "language": None}

    There is deliberately NO fallback/default language — a failed detection
    must never silently let the caller guess a language and proceed as if
    detection had succeeded.
    """

    if not _credentials_configured():
        return {
            "status": "error",
            "error": "not_configured",
            "message": (
                "BHASHINI language detection is not configured. "
                "Missing BHASHINI_INFERENCE_API_KEY."
            ),
            "language": None,
        }

    if not audio_base64:
        return {
            "status": "error",
            "error": "empty_audio",
            "message": "No audio was received for language detection.",
            "language": None,
        }

    try:
        base64.b64decode(audio_base64, validate=True)
    except Exception:
        return {
            "status": "error",
            "error": "invalid_audio",
            "message": "The supplied audio is not valid Base64 data.",
            "language": None,
        }

    service_id = _get_service_ids()["lang_detection"]

    payload = {
        "pipelineTasks": [
            {
                "taskType": "audio-lang-detection",
                "config": {
                    "serviceId": service_id,
                },
            }
        ],
        "inputData": {
            "audio": [
                {"audioContent": audio_base64}
            ]
        },
    }

    response, error = _call_bhashini(payload, timeout=20)

    if error:
        return {
            "status": "error",
            "error": "request_failed",
            "message": error,
            "language": None,
        }

    try:
        pipeline_response = response.get("pipelineResponse", [])

        if not pipeline_response:
            return {
                "status": "error",
                "error": "empty_response",
                "message": "BHASHINI returned no language-detection response.",
                "language": None,
            }

        output = pipeline_response[0].get("output", [])

        if not output:
            return {
                "status": "error",
                "error": "empty_output",
                "message": "BHASHINI did not return a detected language.",
                "language": None,
            }

        first_output = output[0]

        # BHASHINI's audio-lang-detection response has been observed with
        # either a "langPrediction" list (ranked by confidence) or a direct
        # language field, depending on the exact service — handle both
        # rather than assuming one specific shape.
        detected_code = None
        confidence = None

        lang_predictions = first_output.get("langPrediction")
        if isinstance(lang_predictions, list) and lang_predictions:
            top = lang_predictions[0]
            detected_code = top.get("langCode") or top.get("language")
            confidence = top.get("langScore") or top.get("score")
        else:
            detected_code = (
                first_output.get("langCode")
                or first_output.get("source")
                or first_output.get("language")
            )

        if not detected_code:
            return {
                "status": "error",
                "error": "no_language_detected",
                "message": "BHASHINI could not identify the spoken language.",
                "language": None,
            }

        return {
            "status": "success",
            "source": "bhashini_live",
            "language": detected_code,
            "confidence": confidence,
        }

    except Exception as e:
        print(
            "[KalaSetu Bhashini] "
            f"Language detection response parsing error: {type(e).__name__}"
        )

        return {
            "status": "error",
            "error": "invalid_response",
            "message": (
                "BHASHINI returned an unexpected language-detection response."
            ),
            "language": None,
        }


# ============================================================
# 1. SPEECH TO TEXT - ASR
# ============================================================

def speech_to_text(
    audio_base64: str,
    source_language: str = "hi",
) -> dict:
    """
    Convert spoken Indian-language audio into text using
    the real BHASHINI ASR service.

    Args:
        audio_base64:
            Base64-encoded WAV audio.

        source_language:
            ISO language code.
            Examples:
                hi = Hindi
                bn = Bengali
                mr = Marathi
                gu = Gujarati
                ta = Tamil
                te = Telugu
                kn = Kannada

    Returns:
        {
            "status": "success",
            "source": "bhashini_live",
            "language": "...",
            "transcript": "..."
        }

    On failure:
        {
            "status": "error",
            "error": "...",
            "message": "...",
            "transcript": None
        }

    There is deliberately NO fake transcript fallback.
    """

    # --------------------------------------------------------
    # Validate credentials
    # --------------------------------------------------------

    if not _credentials_configured():
        return {
            "status": "error",
            "error": "not_configured",
            "message": (
                "BHASHINI speech recognition is not configured. "
                "Missing BHASHINI_INFERENCE_API_KEY."
            ),
            "language": source_language,
            "transcript": None,
        }

    # --------------------------------------------------------
    # Validate audio
    # --------------------------------------------------------

    if not audio_base64:
        return {
            "status": "error",
            "error": "empty_audio",
            "message": "No audio was received to transcribe.",
            "language": source_language,
            "transcript": None,
        }

    # --------------------------------------------------------
    # Validate base64
    # --------------------------------------------------------

    try:
        base64.b64decode(
            audio_base64,
            validate=True,
        )
    except Exception:
        return {
            "status": "error",
            "error": "invalid_audio",
            "message": "The supplied audio is not valid Base64 data.",
            "language": source_language,
            "transcript": None,
        }

    service_id = _get_service_ids()["asr"]

    # --------------------------------------------------------
    # BHASHINI ASR request
    # --------------------------------------------------------

    payload = {
        "pipelineTasks": [
            {
                "taskType": "asr",
                "config": {
                    "language": {
                        "sourceLanguage": source_language,
                    },
                    "serviceId": service_id,
                    "audioFormat": "wav",
                },
            }
        ],
        "inputData": {
            "audio": [
                {
                    "audioContent": audio_base64,
                }
            ]
        },
    }

    response, error = _call_bhashini(
        payload,
        timeout=30,
    )

    if error:
        return {
            "status": "error",
            "error": "request_failed",
            "message": error,
            "language": source_language,
            "transcript": None,
        }

    # --------------------------------------------------------
    # Parse response
    # --------------------------------------------------------

    try:
        pipeline_response = response.get(
            "pipelineResponse",
            [],
        )

        if not pipeline_response:
            return {
                "status": "error",
                "error": "empty_response",
                "message": (
                    "BHASHINI returned no pipeline response."
                ),
                "language": source_language,
                "transcript": None,
            }

        output = pipeline_response[0].get(
            "output",
            [],
        )

        if not output:
            return {
                "status": "error",
                "error": "empty_output",
                "message": (
                    "BHASHINI did not return a speech transcript."
                ),
                "language": source_language,
                "transcript": None,
            }

        transcript = (
            output[0]
            .get("source", "")
            .strip()
        )

        if not transcript:
            return {
                "status": "error",
                "error": "no_speech_recognized",
                "message": (
                    "BHASHINI could not recognize speech "
                    "in the recording."
                ),
                "language": source_language,
                "transcript": None,
            }

        return {
            "status": "success",
            "source": "bhashini_live",
            "language": source_language,
            "transcript": transcript,
        }

    except Exception as e:
        print(
            "[KalaSetu Bhashini] "
            f"ASR response parsing error: {type(e).__name__}"
        )

        return {
            "status": "error",
            "error": "invalid_response",
            "message": (
                "BHASHINI returned an unexpected ASR response."
            ),
            "language": source_language,
            "transcript": None,
        }


# ============================================================
# 2. TRANSLATION - NMT
# ============================================================

def translate_text(
    text: str,
    source_language: str = "hi",
    target_language: str = "en",
) -> dict:
    """
    Translate text using the real BHASHINI translation service.

    IMPORTANT:
        There is NO simulated/fake translation fallback.

    This prevents the application from appearing to work when
    BHASHINI is actually failing.
    """

    # --------------------------------------------------------
    # Validate input
    # --------------------------------------------------------

    if not text or not text.strip():
        return {
            "status": "error",
            "error": "empty_text",
            "message": "No text was supplied for translation.",
            "translated_text": None,
        }

    # --------------------------------------------------------
    # Validate credentials
    # --------------------------------------------------------

    if not _credentials_configured():
        return {
            "status": "error",
            "error": "not_configured",
            "message": (
                "BHASHINI translation is not configured. "
                "Missing BHASHINI_INFERENCE_API_KEY."
            ),
            "translated_text": None,
        }

    service_id = _get_service_ids()["translation"]

    # --------------------------------------------------------
    # BHASHINI translation request
    # --------------------------------------------------------

    payload = {
        "pipelineTasks": [
            {
                "taskType": "translation",
                "config": {
                    "language": {
                        "sourceLanguage": source_language,
                        "targetLanguage": target_language,
                    },
                    "serviceId": service_id,
                },
            }
        ],
        "inputData": {
            "input": [
                {
                    "source": text,
                }
            ]
        },
    }

    response, error = _call_bhashini(
        payload,
        timeout=30,
    )

    if error:
        return {
            "status": "error",
            "error": "request_failed",
            "message": error,
            "translated_text": None,
        }

    # --------------------------------------------------------
    # Parse response
    # --------------------------------------------------------

    try:
        pipeline_response = response.get(
            "pipelineResponse",
            [],
        )

        if not pipeline_response:
            return {
                "status": "error",
                "error": "empty_response",
                "message": (
                    "BHASHINI returned no translation response."
                ),
                "translated_text": None,
            }

        output = pipeline_response[0].get(
            "output",
            [],
        )

        if not output:
            return {
                "status": "error",
                "error": "empty_output",
                "message": (
                    "BHASHINI did not return translated text."
                ),
                "translated_text": None,
            }

        translated_text = (
            output[0]
            .get("target", "")
            .strip()
        )

        if not translated_text:
            return {
                "status": "error",
                "error": "empty_translation",
                "message": (
                    "BHASHINI returned an empty translation."
                ),
                "translated_text": None,
            }

        return {
            "status": "success",
            "source": "bhashini_live",
            "source_language": source_language,
            "target_language": target_language,
            "translated_text": translated_text,
        }

    except Exception as e:
        print(
            "[KalaSetu Bhashini] "
            f"Translation response parsing error: "
            f"{type(e).__name__}"
        )

        return {
            "status": "error",
            "error": "invalid_response",
            "message": (
                "BHASHINI returned an unexpected "
                "translation response."
            ),
            "translated_text": None,
        }


# ============================================================
# 3. TEXT TO SPEECH - TTS
# ============================================================

def text_to_speech(
    text: str,
    language: str = "hi",
    gender: str = "female",
) -> dict:
    """
    Convert text into speech using BHASHINI TTS.

    NOTE:
        This implementation sends a real TTS inference request.
        The returned audio is Base64 encoded.

    The caller can decode `audio_base64` and play it.
    """

    # --------------------------------------------------------
    # Validate text
    # --------------------------------------------------------

    if not text or not text.strip():
        return {
            "status": "error",
            "error": "empty_text",
            "message": "No text was supplied for speech synthesis.",
            "audio_base64": None,
        }

    # --------------------------------------------------------
    # Validate credentials
    # --------------------------------------------------------

    if not _credentials_configured():
        return {
            "status": "error",
            "error": "not_configured",
            "message": (
                "BHASHINI TTS is not configured. "
                "Missing BHASHINI_INFERENCE_API_KEY."
            ),
            "audio_base64": None,
        }

    service_id = _get_service_ids()["tts"]

    # --------------------------------------------------------
    # BHASHINI TTS request
    # --------------------------------------------------------

    payload = {
        "pipelineTasks": [
            {
                "taskType": "tts",
                "config": {
                    "language": {
                        "sourceLanguage": language,
                    },
                    "serviceId": service_id,
                    "gender": gender,
                },
            }
        ],
        "inputData": {
            "input": [
                {
                    "source": text,
                }
            ]
        },
    }

    response, error = _call_bhashini(
        payload,
        timeout=30,
    )

    if error:
        return {
            "status": "error",
            "error": "request_failed",
            "message": error,
            "audio_base64": None,
        }

    # --------------------------------------------------------
    # Parse TTS response
    # --------------------------------------------------------

    try:
        pipeline_response = response.get(
            "pipelineResponse",
            [],
        )

        if not pipeline_response:
            return {
                "status": "error",
                "error": "empty_response",
                "message": (
                    "BHASHINI returned no TTS response."
                ),
                "audio_base64": None,
            }

        output = pipeline_response[0].get(
            "output",
            [],
        )

        if not output:
            return {
                "status": "error",
                "error": "empty_output",
                "message": (
                    "BHASHINI did not return synthesized audio."
                ),
                "audio_base64": None,
            }

        audio_base64 = (
            output[0].get("audioContent")
            or output[0].get("audio")
            or ""
        )

        if not audio_base64:
            return {
                "status": "error",
                "error": "empty_audio",
                "message": (
                    "BHASHINI returned no audio content."
                ),
                "audio_base64": None,
            }

        return {
            "status": "success",
            "source": "bhashini_live",
            "language": language,
            "gender": gender,
            "audio_base64": audio_base64,
        }

    except Exception as e:
        print(
            "[KalaSetu Bhashini] "
            f"TTS response parsing error: {type(e).__name__}"
        )

        return {
            "status": "error",
            "error": "invalid_response",
            "message": (
                "BHASHINI returned an unexpected TTS response."
            ),
            "audio_base64": None,
        }
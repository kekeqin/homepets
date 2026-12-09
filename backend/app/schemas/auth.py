from pydantic import BaseModel, Field


class SmsCodeRequest(BaseModel):
    phone: str = Field(min_length=11, max_length=11, pattern=r"^1\d{10}$")


class SmsCodeResponse(BaseModel):
    cooldown_seconds: int
    dev_code: str | None = None


class LoginRequest(BaseModel):
    phone: str = Field(min_length=11, max_length=11, pattern=r"^1\d{10}$")
    code: str = Field(min_length=4, max_length=8, pattern=r"^\d+$")


class AppleLoginRequest(BaseModel):
    identity_token: str = Field(min_length=1)
    authorization_code: str | None = Field(default=None, min_length=1)
    nonce: str | None = Field(default=None, min_length=1, max_length=256)
    full_name: str | None = Field(default=None, min_length=1, max_length=100)


class AccountDeletionRequest(BaseModel):
    public_id: str = Field(min_length=6, max_length=6)
    sms_code: str | None = Field(default=None, pattern=r"^\d{4,8}$")
    apple: AppleLoginRequest | None = None


class TokenResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"
    expires_in: int = Field(description="Access token lifetime in seconds")


class UserResponse(BaseModel):
    id: int
    purchase_identity: str | None = None
    public_id: str
    phone: str | None
    nickname: str
    role: str
    avatar_url: str | None
    points: int
    family_id: int | None

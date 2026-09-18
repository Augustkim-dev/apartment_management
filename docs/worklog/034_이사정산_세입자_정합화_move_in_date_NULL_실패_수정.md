# 034. 이사정산 세입자 정합화 시 move_in_date NULL로 실패하는 문제 수정

**날짜**: 2026-09-18
**관련 작업**: `lib/services/move-settlement.service.ts`, `app/api/move-settlements/route.ts`, `app/dashboard/move-settlements/new/page.tsx`

## 개요

305호 이사정산 등록을 4단계까지 진행한 뒤 [정산 실행]을 누르면 **"이사 정산 생성에 실패했습니다."** 토스트만 뜨고 정산이 생성되지 않는 문제. 추정 미리보기(3단계, 56,050원)는 정상이었다. 코드와 운영 DB 조회로 원인을 확정하고 수정했다.

## 원인

[worklog 032](032_이사정산_퇴거자_세입자_불일치_수정.md)에서 추가한 `getActiveTenant()`의 **세입자 정합화 INSERT가 NOT NULL 제약 위반**으로 예외를 던졌다.

1. 305호는 `units.tenant_name` = "(주)유신토건"인데 `tenants` active 행은 "신승구"(id 21) → 불일치로 정합화 분기 진입
2. 신승구 행을 `moved_out`으로 UPDATE (트랜잭션 밖이라 즉시 커밋)
3. 유신토건 행 INSERT 시 `move_in_date`에 `units.move_in_date`를 넣는데 이 값이 **NULL** → `tenants.move_in_date DATE NOT NULL` + `STRICT_TRANS_TABLES` → `Column 'move_in_date' cannot be null`
4. 예외가 API catch로 가서 500 `{success:false, error}` 응답. 프론트는 `data.message`만 읽어 기본 문구 표시

### 근거 데이터 (운영 DB)

- `units` 305: `move_in_date = NULL` — 48호실 중 **47호실이 NULL**(201호만 값 있음)
- `tenants` 305: 신승구 1행만 존재, `status='moved_out'`, `updated_at = 2026-09-18 15:47:38` (정산 시도 시각과 일치) → 실패 후 **active 세입자 0명** 상태로 남음
- `move_settlements` 305: 0건
- 추정 미리보기는 `tenants`를 건드리지 않고 `unit_bills.current_reading`(8월 3806.0)만 읽어 정상. 사용량 263 = 4069.1 − 3806.0

### 영향 범위

정합화 분기를 타는 호실 15개(201, 202, 203, 208, 213, 301, 302, 305, 307, 309, 310, 312, 401, 403, 413) 중 201호를 제외한 14개가 `move_in_date NULL`이라 동일하게 실패. 309호는 active 세입자가 2명.

## 수정 내용

### 1. `getActiveTenant()` — `lib/services/move-settlement.service.ts`

- **INSERT 먼저, UPDATE 나중**: 새 세입자 행 INSERT가 성공한 뒤에만 기존 active 행을 `moved_out` 처리. 두 작업을 `transaction()`으로 묶어 실패 시 "active 0명" 상태가 남지 않게 함
- **active 행 전부 조회**(`LIMIT 1` 제거) → 여러 개 남아있으면 전부 `moved_out` 처리 (309호 대응)
- **`move_in_date` 폴백** 함수 `resolveMoveInDateFallback()` 추가:
  1. `units.move_in_date`
  2. 해당 호실 최근 `moved_out` 세입자의 `move_out_date`
  3. 해당 호실 최근 regular 청구서의 청구기간 시작일
  4. 오늘 날짜
  - 305호는 3단계(2026-07-10)로 채워짐을 확인

### 2. API 오류 응답 — `app/api/move-settlements/route.ts`

POST catch의 500 응답에 `message: "이사 정산 생성 중 오류가 발생했습니다: {error.message}"` 추가. 프론트가 실제 원인을 표시할 수 있게 함.

### 3. 프론트 토스트 — `app/dashboard/move-settlements/new/page.tsx`

`toast.error(data.message || data.error || '...')` — 추정 미리보기 쪽과 동일 패턴으로 통일.

## 데이터 보정

- 305호: 별도 보정 불필요. 코드 수정 후 재시도하면 정합화가 유신토건 active 행을 새로 만들고 정산이 진행됨. 신승구 행은 이미 `moved_out`(날짜 NULL)로 남아 있으나 원래 stale 데이터라 그대로 둠.
- `units.move_in_date` NULL 47호실 백필은 원천 자료가 없어 범위 밖. 폴백 로직으로 흡수.

## 검증

- `tsc --noEmit`, `eslint`: 수정 파일에 신규 오류 없음 (기존 `any` 지적만 잔존)
- 폴백 조회 쿼리를 305호에 대해 읽기 전용으로 실행해 2026-07-10이 선택되는 것 확인
- ⏳ **라이브 검증 보류**: 배포 후 관리자가 305호 이사정산 재실행 → 정산 생성·상세 페이지 이동, `tenants`에 유신토건 행(`moved_out`, `move_out_date=2026-09-18`, `move_out_reading=4069.10`) 생성 확인. 2026-09 monthly_bill이 없으므로 `unit_bills` move_out 행은 생기지 않는 것이 정상.

## 후속 과제

- [worklog 032](032_이사정산_퇴거자_세입자_불일치_수정.md) 후속과 동일: 유저 등록 시 `tenants`까지 동기화하는 소스 레벨 통합. 정합화 로직은 여전히 증상 차단.
- `units.move_in_date` 백필 (입주 계약 자료 확보 시)

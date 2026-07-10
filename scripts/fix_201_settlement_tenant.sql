-- =============================================================
-- 201호(unit_id=1) 이사정산(move_settlements id=9) 퇴거자 보정
-- =============================================================
-- 문제: 정산 퇴거자가 옛 세입자 "이항"으로 표시됨.
--       실제 이번 퇴거자는 현재 세입자 "박현주"(users id=71).
-- 원인: tenants 테이블에 박현주가 없어(유저관리는 users/units만 동기화),
--       이사정산 getActiveTenant가 stale한 이항을 집음.
-- 참고: 재발 방지는 move-settlement.service.ts 코드 수정으로 처리(worklog 032).
--
-- 실행 전 백업 권장. 트랜잭션으로 감싸 실행.
-- =============================================================

START TRANSACTION;

-- 1) 박현주를 tenants에 추가 (이번 실제 퇴거자). contact는 users id=71 값.
INSERT INTO tenants (unit_id, name, contact, email, status, move_in_date, move_out_date, move_in_reading, move_out_reading)
VALUES (1, '박현주', '01030917886', NULL, 'moved_out', '2026-02-06', '2026-07-10', NULL, 5408.90);
SET @phj = LAST_INSERT_ID();

-- 2) 정산 id=9의 퇴거자를 박현주로 교체
UPDATE move_settlements SET outgoing_tenant_id = @phj WHERE id = 9;

-- 3) 이항 레코드에 이번 정산이 잘못 찍은 퇴거정보 정리
--    (이항은 박현주 입주 전에 나감. 정확한 날짜/검침값 불명이라 근사치. 필요 시 관리자 조정)
UPDATE tenants
SET move_out_reading = NULL, move_out_date = '2026-02-06'
WHERE id = 1;

-- 4) (조건부) 2026-07 monthly_bill이 있어 move_out unit_bill이 생성됐다면 스냅샷도 교체.
--    최신 monthly_bill이 2026-06이면 생성 안 됐을 것(영향 0행). 존재 시에만 반영됨.
UPDATE unit_bills
SET tenant_id = @phj, tenant_name_snapshot = '박현주', contact_snapshot = '01030917886'
WHERE move_settlement_id = 9 AND bill_type = 'move_out';

-- 5) (선택) 박현주는 퇴거했으므로 로그인 계정도 비활성화 (다른 퇴거자와 일관)
UPDATE users SET status = 'inactive', updated_at = NOW()
WHERE id = 71 AND unit_id = 1;

-- 확인 후 문제 없으면 COMMIT, 아니면 ROLLBACK
COMMIT;

-- 검증 쿼리 (실행 후 확인용)
-- SELECT ms.id, ms.unit_id, ms.outgoing_tenant_id, t.name AS outgoing_name
-- FROM move_settlements ms JOIN tenants t ON ms.outgoing_tenant_id = t.id
-- WHERE ms.id = 9;   -- outgoing_name = '박현주' 여야 함

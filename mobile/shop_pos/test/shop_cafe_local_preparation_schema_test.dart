import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/shop_cafe_local_preparation_schema.dart';
import 'package:supermega_shop/shop_cafe_order_contract.dart';

void main() {
  group('Cafe local preparation storage history', () {
    test('accepts contiguous preparation across line-preserving table moves',
        () {
      final first = _createTicket();
      final second = _moveTicket(first, commandId: 'move-1', table: 'T-09');
      final third = _moveTicket(second, commandId: 'move-2', table: 'T-12');

      final events = [
        _row(
          _event(
            operationId: 'prepare-start',
            ticket: first,
            lineId: 'tea',
            sequence: 1,
            fromState: 'pending_local',
            toState: 'preparing_local',
          ),
        ),
        _row(
          _event(
            operationId: 'prepare-ready',
            ticket: second,
            lineId: 'tea',
            sequence: 2,
            fromState: 'preparing_local',
            toState: 'ready_local',
          ),
        ),
        _row(
          _event(
            operationId: 'prepare-served',
            ticket: third,
            lineId: 'tea',
            sequence: 3,
            fromState: 'ready_local',
            toState: 'served_local',
          ),
        ),
      ];

      expect(
        cafeLocalPreparationStorageRowsValid(
          events: events,
          orders: [_orderRow(third)],
        ),
        isTrue,
      );
    });

    test('rejects an event snapshot newer than the stored order', () {
      final first = _createTicket();
      final later = _moveTicket(first, commandId: 'move', table: 'T-09');

      expect(
        cafeLocalPreparationStorageRowsValid(
          events: [
            _row(
              _event(
                operationId: 'prepare',
                ticket: later,
                lineId: 'tea',
                sequence: 1,
                fromState: 'pending_local',
                toState: 'preparing_local',
              ),
            ),
          ],
          orders: [_orderRow(first)],
        ),
        isFalse,
      );
    });

    test('rejects decreasing ticket versions within one line history', () {
      final first = _createTicket();
      final later = _moveTicket(first, commandId: 'move', table: 'T-09');

      expect(
        cafeLocalPreparationStorageRowsValid(
          events: [
            _row(
              _event(
                operationId: 'prepare-start',
                ticket: later,
                lineId: 'tea',
                sequence: 1,
                fromState: 'pending_local',
                toState: 'preparing_local',
              ),
            ),
            _row(
              _event(
                operationId: 'prepare-ready',
                ticket: first,
                lineId: 'tea',
                sequence: 2,
                fromState: 'preparing_local',
                toState: 'ready_local',
              ),
            ),
          ],
          orders: [_orderRow(later)],
        ),
        isFalse,
      );
    });

    test('rejects conflicting canonical snapshots at one order version', () {
      final first = _createTicket();
      final branchA = _moveTicket(
        first,
        commandId: 'move-a',
        table: 'T-09',
      );
      final branchB = _moveTicket(
        first,
        commandId: 'move-b',
        table: 'T-10',
      );
      final current = _moveTicket(
        branchA,
        commandId: 'move-current',
        table: 'T-12',
      );

      expect(branchA.version, branchB.version);
      expect(branchA.lastCommandFingerprint, isNot(branchB.lastCommandFingerprint));
      expect(
        cafeLocalPreparationStorageRowsValid(
          events: [
            _row(
              _event(
                operationId: 'tea-start',
                ticket: branchA,
                lineId: 'tea',
                sequence: 1,
                fromState: 'pending_local',
                toState: 'preparing_local',
              ),
            ),
            _row(
              _event(
                operationId: 'coffee-start',
                ticket: branchB,
                lineId: 'coffee',
                sequence: 1,
                fromState: 'pending_local',
                toState: 'preparing_local',
              ),
            ),
          ],
          orders: [_orderRow(current)],
        ),
        isFalse,
      );
    });

    test('requires an event at the current version to equal current ticket',
        () {
      final first = _createTicket();
      final branchA = _moveTicket(
        first,
        commandId: 'move-a',
        table: 'T-09',
      );
      final branchB = _moveTicket(
        first,
        commandId: 'move-b',
        table: 'T-10',
      );

      expect(branchA.version, branchB.version);
      expect(
        cafeLocalPreparationStorageRowsValid(
          events: [
            _row(
              _event(
                operationId: 'prepare',
                ticket: branchA,
                lineId: 'tea',
                sequence: 1,
                fromState: 'pending_local',
                toState: 'preparing_local',
              ),
            ),
          ],
          orders: [_orderRow(branchB)],
        ),
        isFalse,
      );
    });

    test('rejects unknown and missing current orders', () {
      final ticket = _createTicket();
      final event = _row(
        _event(
          operationId: 'prepare',
          ticket: ticket,
          lineId: 'tea',
          sequence: 1,
          fromState: 'pending_local',
          toState: 'preparing_local',
        ),
      );

      expect(
        cafeLocalPreparationStorageRowsValid(
          events: [event],
          orders: const [],
        ),
        isFalse,
      );

      final different = _createTicket(
        ticketId: 'different-order',
        commandId: 'different-create',
      );
      expect(
        cafeLocalPreparationStorageRowsValid(
          events: [event],
          orders: [_orderRow(different)],
        ),
        isFalse,
      );
    });

    test('rejects a missing current preparation line', () {
      final first = _createTicket();
      final withoutTea = applyCafeOrderCommand(
        first,
        CafeOrderCommand(
          id: 'remove-tea',
          ticketId: first.id,
          expectedVersion: first.version,
          lines: [first.lines.singleWhere((line) => line.id == 'coffee')],
          serviceContext: first.serviceContext,
        ),
        const {},
      );

      expect(
        cafeLocalPreparationStorageRowsValid(
          events: [
            _row(
              _event(
                operationId: 'prepare',
                ticket: first,
                lineId: 'tea',
                sequence: 1,
                fromState: 'pending_local',
                toState: 'preparing_local',
              ),
            ),
          ],
          orders: [_orderRow(withoutTea)],
        ),
        isFalse,
      );
    });

    test('rejects a current line changed after preparation snapshot', () {
      final first = _createTicket();
      final changed = applyCafeOrderCommand(
        first,
        CafeOrderCommand(
          id: 'change-tea',
          ticketId: first.id,
          expectedVersion: first.version,
          lines: [
            CafeOrderLine.local(
              id: 'tea',
              productId: 'tea',
              productName: 'Tea',
              quantity: 2,
              baseUnitPriceMmk: 2500,
              remark: '',
              modifiers: const [],
            ),
            first.lines.singleWhere((line) => line.id == 'coffee'),
          ],
          serviceContext: first.serviceContext,
        ),
        const {},
      );

      expect(
        cafeLocalPreparationStorageRowsValid(
          events: [
            _row(
              _event(
                operationId: 'prepare',
                ticket: first,
                lineId: 'tea',
                sequence: 1,
                fromState: 'pending_local',
                toState: 'preparing_local',
              ),
            ),
          ],
          orders: [_orderRow(changed)],
        ),
        isFalse,
      );
    });

    test('rejects a current line changed into a routed line', () {
      final first = _createTicket();
      final routed = applyCafeOrderCommand(
        first,
        CafeOrderCommand(
          id: 'route-tea',
          ticketId: first.id,
          expectedVersion: first.version,
          lines: [
            CafeOrderLine(
              id: 'tea',
              productId: 'tea',
              productName: 'Tea',
              quantity: 1,
              baseUnitPriceMmk: 2500,
              remark: '',
              preparationStation: 'kitchen',
              modifiers: const [],
            ),
            first.lines.singleWhere((line) => line.id == 'coffee'),
          ],
          serviceContext: first.serviceContext,
        ),
        const {},
      );

      expect(
        cafeLocalPreparationStorageRowsValid(
          events: [
            _row(
              _event(
                operationId: 'prepare',
                ticket: first,
                lineId: 'tea',
                sequence: 1,
                fromState: 'pending_local',
                toState: 'preparing_local',
              ),
            ),
          ],
          orders: [_orderRow(routed)],
        ),
        isFalse,
      );
    });

    test('rejects duplicate operation IDs across different lines', () {
      final ticket = _createTicket();

      expect(
        cafeLocalPreparationStorageRowsValid(
          events: [
            _row(
              _event(
                operationId: 'duplicate-operation',
                ticket: ticket,
                lineId: 'tea',
                sequence: 1,
                fromState: 'pending_local',
                toState: 'preparing_local',
              ),
            ),
            _row(
              _event(
                operationId: 'duplicate-operation',
                ticket: ticket,
                lineId: 'coffee',
                sequence: 1,
                fromState: 'pending_local',
                toState: 'preparing_local',
              ),
            ),
          ],
          orders: [_orderRow(ticket)],
        ),
        isFalse,
      );
    });

    test('rejects gaps and noncanonical preparation transitions', () {
      final ticket = _createTicket();

      expect(
        cafeLocalPreparationStorageRowsValid(
          events: [
            _row(
              _event(
                operationId: 'ready-without-start',
                ticket: ticket,
                lineId: 'tea',
                sequence: 2,
                fromState: 'preparing_local',
                toState: 'ready_local',
              ),
            ),
          ],
          orders: [_orderRow(ticket)],
        ),
        isFalse,
      );

      final valid = _row(
        _event(
          operationId: 'prepare',
          ticket: ticket,
          lineId: 'tea',
          sequence: 1,
          fromState: 'pending_local',
          toState: 'preparing_local',
        ),
      );
      final noncanonical = Map<String, Object?>.from(valid)
        ..['ticket_fingerprint'] = '0' * 64;

      expect(
        cafeLocalPreparationStorageRowsValid(
          events: [noncanonical],
          orders: [_orderRow(ticket)],
        ),
        isFalse,
      );
    });

    test('rejects duplicate and noncanonical current order rows', () {
      final ticket = _createTicket();
      final event = _row(
        _event(
          operationId: 'prepare',
          ticket: ticket,
          lineId: 'tea',
          sequence: 1,
          fromState: 'pending_local',
          toState: 'preparing_local',
        ),
      );

      expect(
        cafeLocalPreparationStorageRowsValid(
          events: [event],
          orders: [_orderRow(ticket), _orderRow(ticket)],
        ),
        isFalse,
      );

      final noncanonicalOrder = _orderRow(ticket);
      noncanonicalOrder['ticket_json'] =
          '${noncanonicalOrder['ticket_json']} ';

      expect(
        cafeLocalPreparationStorageRowsValid(
          events: [event],
          orders: [noncanonicalOrder],
        ),
        isFalse,
      );
    });

    test('event replay matching binds all request identity fields', () {
      final ticket = _createTicket();
      final event = _event(
        operationId: 'prepare',
        ticket: ticket,
        lineId: 'tea',
        sequence: 1,
        fromState: 'pending_local',
        toState: 'preparing_local',
      );

      expect(
        event.matches(
          expectedOperationId: 'prepare',
          expectedOrderId: ticket.id,
          expectedLineId: 'tea',
          expectedTicketVersion: ticket.version,
          expectedFromState: 'pending_local',
        ),
        isTrue,
      );
      expect(
        event.matches(
          expectedOperationId: 'prepare',
          expectedOrderId: ticket.id,
          expectedLineId: 'tea',
          expectedTicketVersion: ticket.version + 1,
          expectedFromState: 'pending_local',
        ),
        isFalse,
      );
      expect(
        event.matches(
          expectedOperationId: 'prepare',
          expectedOrderId: ticket.id,
          expectedLineId: 'coffee',
          expectedTicketVersion: ticket.version,
          expectedFromState: 'pending_local',
        ),
        isFalse,
      );
    });
  });
}

CafeOrderTicket _createTicket({
  String ticketId = 'fictional-order',
  String commandId = 'create',
}) =>
    applyCafeOrderCommand(
      null,
      CafeOrderCommand(
        id: commandId,
        ticketId: ticketId,
        expectedVersion: 0,
        serviceContext: const CafeServiceContext(
          areaLabel: 'Hall',
          tableLabel: 'T-04',
        ),
        lines: [
          CafeOrderLine.local(
            id: 'tea',
            productId: 'tea',
            productName: 'Tea',
            quantity: 1,
            baseUnitPriceMmk: 2500,
            remark: '',
            modifiers: const [],
          ),
          CafeOrderLine.local(
            id: 'coffee',
            productId: 'coffee',
            productName: 'Coffee',
            quantity: 1,
            baseUnitPriceMmk: 3000,
            remark: '',
            modifiers: const [],
          ),
        ],
      ),
      const {},
    );

CafeOrderTicket _moveTicket(
  CafeOrderTicket current, {
  required String commandId,
  required String table,
}) =>
    applyCafeOrderCommand(
      current,
      CafeOrderCommand(
        id: commandId,
        ticketId: current.id,
        expectedVersion: current.version,
        lines: current.lines,
        serviceContext: CafeServiceContext(
          areaLabel: 'Hall',
          tableLabel: table,
        ),
      ),
      const {},
    );

CafeLocalPreparationEvent _event({
  required String operationId,
  required CafeOrderTicket ticket,
  required String lineId,
  required int sequence,
  required String fromState,
  required String toState,
}) =>
    CafeLocalPreparationEvent(
      operationId: operationId,
      orderId: ticket.id,
      lineId: lineId,
      ticket: ticket,
      sequence: sequence,
      fromState: fromState,
      toState: toState,
      createdAtMillis: 1000 + sequence,
    );

Map<String, Object?> _row(CafeLocalPreparationEvent event) => {
  'operation_id': event.operationId,
  'order_id': event.orderId,
  'line_id': event.lineId,
  'ticket_version': event.ticketVersion,
  'ticket_fingerprint': event.ticketFingerprint,
  'ticket_json': event.ticketJson,
  'sequence': event.sequence,
  'from_state': event.fromState,
  'to_state': event.toState,
  'created_at_millis': event.createdAtMillis,
};

Map<String, Object?> _orderRow(CafeOrderTicket ticket) => {
  'id': ticket.id,
  'ticket_json': jsonEncode(ticket.toJson()),
};

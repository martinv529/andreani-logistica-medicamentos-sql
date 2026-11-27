/* =====================================================================
   TP Ingeniería de Datos I - ANDREANI
   Etapa 2 - Script 04: triggers.

   Se usan triggers solo para reglas que involucran varias tablas o
   cantidades acumuladas y que deben cumplirse por cualquier vía de
   modificación (procedimiento, carga masiva o sentencia directa), y para
   una automatización (estado del pedido). Un error en un trigger revierte
   la sentencia completa.
   ===================================================================== */

USE AndreaniLogistica;
GO
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO

-- T1. Inmutabilidad del picking resuelto (RN8, auditoría GMP).
-- Un picking CONFIRMADO o BLOQUEADO es un hecho registrado: no puede
-- modificarse ni eliminarse. Así una confirmación no puede repetirse ni
-- deshacerse por fuera del circuito, y el stock se descuenta una sola vez.
-- Tampoco se permite cambiar el lote, la cantidad o la línea de una
-- asignación: la corrección es un nuevo picking.
CREATE OR ALTER TRIGGER dbo.trg_Picking_Inmutable
ON dbo.Picking
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (
        SELECT 1
        FROM deleted d
        WHERE d.estado <> 'ASIGNADO'
          AND NOT EXISTS (
              SELECT 1 FROM inserted i
              WHERE i.id_picking = d.id_picking
                AND i.estado = d.estado
                AND i.cantidad = d.cantidad
                AND i.id_lote = d.id_lote
                AND ISNULL(i.motivo_bloqueo, '') = ISNULL(d.motivo_bloqueo, '')
                AND i.fecha_hora_resolucion = d.fecha_hora_resolucion))
        THROW 50101, 'Un picking confirmado o bloqueado no puede modificarse ni eliminarse.', 1;

    IF EXISTS (
        SELECT 1
        FROM inserted i
        JOIN deleted d ON d.id_picking = i.id_picking
        WHERE i.id_lote <> d.id_lote
           OR i.cantidad <> d.cantidad
           OR i.id_pedido <> d.id_pedido
           OR i.id_producto <> d.id_producto
           OR i.id_operario <> d.id_operario)
        THROW 50102, 'No se puede cambiar el lote, la cantidad, la línea ni el operario de una asignación: registre un nuevo picking.', 1;
END;
GO

-- T2. Reglas de empaque (RN9, RN10, RN11).
-- Se controlan en ContenidoCaja porque dependen de Picking, Pedido, Caja,
-- Producto y CargaDespacho, y de cantidades acumuladas entre varias filas.
CREATE OR ALTER TRIGGER dbo.trg_ContenidoCaja_Validar
ON dbo.ContenidoCaja
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;

    -- Una caja ya cargada (carga pendiente o recibida) no puede cambiar su contenido
    IF EXISTS (
        SELECT 1
        FROM (SELECT id_caja FROM inserted UNION SELECT id_caja FROM deleted) x
        JOIN dbo.CargaDespacho cd ON cd.id_caja = x.id_caja
        WHERE cd.resultado IN ('PENDIENTE','RECIBIDA'))
        THROW 50111, 'La caja ya fue cargada para su despacho: su contenido no puede modificarse.', 1;

    IF NOT EXISTS (SELECT 1 FROM inserted) RETURN;

    -- RN9: solo se empacan pickings confirmados
    IF EXISTS (
        SELECT 1 FROM inserted i
        JOIN dbo.Picking p ON p.id_picking = i.id_picking
        WHERE p.estado <> 'CONFIRMADO')
        THROW 50112, 'Solo pueden empacarse pickings confirmados (RN9).', 1;

    -- RN9: la suma empacada de un picking no puede superar su cantidad confirmada
    IF EXISTS (
        SELECT 1
        FROM dbo.Picking p
        JOIN (SELECT DISTINCT id_picking FROM inserted) i ON i.id_picking = p.id_picking
        WHERE (SELECT SUM(cc.cantidad) FROM dbo.ContenidoCaja cc WHERE cc.id_picking = p.id_picking) > p.cantidad)
        THROW 50113, 'La cantidad empacada supera la cantidad confirmada del picking (RN9).', 1;

    -- RN10: todo el contenido debe ir al mismo destino que la caja
    IF EXISTS (
        SELECT 1 FROM inserted i
        JOIN dbo.Caja c    ON c.id_caja = i.id_caja
        JOIN dbo.Picking p ON p.id_picking = i.id_picking
        JOIN dbo.Pedido pe ON pe.id_pedido = p.id_pedido
        WHERE pe.id_destino <> c.id_destino)
        THROW 50114, 'Destino incompatible: el pedido del picking no tiene el mismo destino que la caja (RN10).', 1;

    -- RN11: conservación compatible (misma condición de cadena de frío y
    -- rangos de temperatura que se superponen)
    IF EXISTS (
        SELECT 1
        FROM dbo.ContenidoCaja cc
        JOIN dbo.Picking p   ON p.id_picking = cc.id_picking
        JOIN dbo.Producto pr ON pr.id_producto = p.id_producto
        WHERE cc.id_caja IN (SELECT id_caja FROM inserted)
        GROUP BY cc.id_caja
        HAVING COUNT(DISTINCT CAST(pr.cadena_frio AS TINYINT)) > 1
            OR MAX(pr.temp_min) > MIN(pr.temp_max))
        THROW 50115, 'Conservación incompatible: la caja mezclaría productos con distintas condiciones de temperatura (RN11).', 1;
END;
GO

-- T3. Reglas de carga y transporte (RN13) e integridad del historial (RN14).
CREATE OR ALTER TRIGGER dbo.trg_CargaDespacho_Validar
ON dbo.CargaDespacho
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    -- Una carga ya resuelta (recibida o rechazada) no puede modificarse, y
    -- nunca se cambia la caja o la parada de una carga
    IF EXISTS (
        SELECT 1 FROM inserted i
        JOIN deleted d ON d.id_carga = i.id_carga
        WHERE d.resultado <> 'PENDIENTE'
           OR i.id_caja <> d.id_caja
           OR i.id_entrega <> d.id_entrega)
        THROW 50121, 'Una carga resuelta no puede modificarse, ni cambiarse su caja o su parada (RN14).', 1;

    -- La caja debe tener contenido
    IF EXISTS (
        SELECT 1 FROM inserted i
        WHERE NOT EXISTS (SELECT 1 FROM dbo.ContenidoCaja cc WHERE cc.id_caja = i.id_caja))
        THROW 50122, 'No se puede cargar una caja vacía.', 1;

    -- RN13: la parada debe ser del mismo destino que la caja
    IF EXISTS (
        SELECT 1 FROM inserted i
        JOIN dbo.Caja c    ON c.id_caja = i.id_caja
        JOIN dbo.Entrega e ON e.id_entrega = i.id_entrega
        WHERE c.id_destino <> e.id_destino)
        THROW 50123, 'Destino incompatible: la caja no corresponde al destino de la parada (RN13).', 1;

    -- RN13: una caja con cadena de frío solo viaja en un vehículo refrigerado
    IF EXISTS (
        SELECT 1 FROM inserted i
        JOIN dbo.Entrega e  ON e.id_entrega = i.id_entrega
        JOIN dbo.Ruta r     ON r.id_ruta = e.id_ruta
        JOIN dbo.Vehiculo v ON v.id_vehiculo = r.id_vehiculo
        WHERE v.refrigerado = 0
          AND dbo.fn_caja_requiere_frio(i.id_caja) = 1)
        THROW 50124, 'Vehículo no apto: la caja contiene productos de cadena de frío y el vehículo no es refrigerado (RN13).', 1;

    -- No se cargan cajas en rutas ya finalizadas
    IF NOT EXISTS (SELECT 1 FROM deleted)
       AND EXISTS (
        SELECT 1 FROM inserted i
        JOIN dbo.Entrega e ON e.id_entrega = i.id_entrega
        JOIN dbo.Ruta r    ON r.id_ruta = e.id_ruta
        WHERE r.estado = 'FINALIZADA')
        THROW 50125, 'No se pueden cargar cajas en una ruta finalizada.', 1;
END;
GO

-- T4. Automatización: mantiene el estado de los pedidos alcanzados por una
-- carga o una recepción. DESPACHADO cuando alguna de sus cajas fue cargada;
-- ENTREGADO cuando todas sus cantidades solicitadas fueron recibidas.
-- Se eligió un trigger porque el estado depende de varias tablas y debe
-- actualizarse ante cualquier registro de carga o recepción.
CREATE OR ALTER TRIGGER dbo.trg_CargaDespacho_EstadoPedido
ON dbo.CargaDespacho
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    ;WITH pedidos_afectados AS (
        SELECT DISTINCT p.id_pedido
        FROM inserted i
        JOIN dbo.ContenidoCaja cc ON cc.id_caja = i.id_caja
        JOIN dbo.Picking p        ON p.id_picking = cc.id_picking
    )
    UPDATE pe
    SET estado = CASE
                    WHEN NOT EXISTS (
                        SELECT 1 FROM dbo.vw_AvanceLineaPedido a
                        WHERE a.id_pedido = pe.id_pedido
                          AND a.cantidad_recibida < a.cantidad_solicitada)
                    THEN 'ENTREGADO'
                    ELSE 'DESPACHADO'
                 END
    FROM dbo.Pedido pe
    JOIN pedidos_afectados pa ON pa.id_pedido = pe.id_pedido
    WHERE pe.estado <> 'RECHAZADO';
END;
GO

PRINT 'Script 04: triggers creados.';
GO

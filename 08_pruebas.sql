/* =====================================================================
   TP Ingeniería de Datos I - ANDREANI
   Etapa 2 - Script 08: validación de la solución.

   A. Verificación de la carga y de los indicadores (valores esperados
      calculados de forma independiente por la simulación que generó los
      datos).
   B. Circuito completo: pedido -> FEFO -> confirmación -> stock ->
      empaque -> carga -> salida -> recepción -> estado del pedido.
   C. Situaciones de error y reglas del negocio.
   D. Seguridad: comportamiento de cada perfil.

   Cada prueba de B, C y D corre en una transacción que se revierte al
   final: la base queda igual que después del script 05 y los KPIs del
   script 07 siguen siendo reproducibles. Los resultados se juntan en una
   variable de tabla (no la afecta el ROLLBACK) y se listan al final con
   estado OK o DIFERENCIA.
   ===================================================================== */

USE AndreaniLogistica;
GO
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
SET NOCOUNT ON;
GO

IF OBJECT_ID('tempdb..#resultados') IS NOT NULL DROP TABLE #resultados;
CREATE TABLE #resultados (
    id          INT IDENTITY(1,1) PRIMARY KEY,
    prueba      VARCHAR(120)  NOT NULL,
    esperado    VARCHAR(60)   NOT NULL,
    obtenido    VARCHAR(400)  NULL,
    estado      VARCHAR(10)   NOT NULL
);
GO

/* ---------------------------------------------------------------------
   Procedimientos auxiliares de prueba (se eliminan al final del script)
   --------------------------------------------------------------------- */

-- Prepara un pedido de prueba de una línea y, según los parámetros, lo
-- valida, asigna por FEFO, confirma, crea una caja y la empaca.
CREATE OR ALTER PROCEDURE dbo.sp_test_preparar
    @id_producto INT,
    @cantidad    INT,
    @id_destino  INT,
    @fecha       DATETIME2(0),
    @confirmar   BIT = 1,
    @crear_caja  BIT = 1,
    @empacar     BIT = 1,
    @id_pedido   INT = NULL OUTPUT,
    @id_picking  INT = NULL OUTPUT,
    @id_caja     INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @sufijo VARCHAR(12) = LEFT(REPLACE(CONVERT(VARCHAR(36), NEWID()), '-', ''), 12);
    DECLARE @t DATETIME2(0);

    INSERT INTO dbo.Pedido (id_empresa, nro_orden, id_destino, fecha_recepcion, fecha_solicitada, estado)
    SELECT id_empresa, 'TST-' + @sufijo, @id_destino, @fecha, DATEADD(DAY, 1, CAST(@fecha AS DATE)), 'RECIBIDO'
    FROM dbo.Producto WHERE id_producto = @id_producto;
    SET @id_pedido = SCOPE_IDENTITY();

    INSERT INTO dbo.DetallePedido (id_pedido, id_producto, cantidad) VALUES (@id_pedido, @id_producto, @cantidad);

    EXEC dbo.sp_validar_pedido @id_pedido = @id_pedido;
    SET @t = DATEADD(MINUTE, 1, @fecha);
    EXEC dbo.sp_asignar_picking @id_pedido = @id_pedido, @id_producto = @id_producto, @id_operario = 1,
                                @fecha_hora = @t, @mostrar = 0;

    SELECT @id_picking = MIN(id_picking) FROM dbo.Picking WHERE id_pedido = @id_pedido;

    IF @confirmar = 1
    BEGIN
        DECLARE @nro VARCHAR(30), @cant INT, @res VARCHAR(10);
        SELECT @nro = l.nro_lote, @cant = p.cantidad
        FROM dbo.Picking p JOIN dbo.Lote l ON l.id_lote = p.id_lote
        WHERE p.id_picking = @id_picking;
        SET @t = DATEADD(MINUTE, 5, @fecha);
        EXEC dbo.sp_confirmar_picking @id_picking = @id_picking, @nro_lote_escaneado = @nro,
                                      @cantidad_escaneada = @cant, @fecha_hora = @t, @resultado = @res OUTPUT;
    END;

    IF @crear_caja = 1
    BEGIN
        DECLARE @qr VARCHAR(64) = 'TST-QR-' + @sufijo, @cb VARCHAR(30) = 'TST-CB-' + @sufijo;
        SET @t = DATEADD(MINUTE, 30, @fecha);
        EXEC dbo.sp_crear_caja @id_destino = @id_destino, @codigo_qr = @qr, @codigo_barras = @cb,
                               @fecha_hora = @t, @id_caja = @id_caja OUTPUT;
        IF @empacar = 1
        BEGIN
            DECLARE @q INT = (SELECT cantidad FROM dbo.Picking WHERE id_picking = @id_picking);
            EXEC dbo.sp_empacar @id_caja = @id_caja, @id_picking = @id_picking, @cantidad = @q;
        END;
    END;
END;
GO

-- Crea una ruta planificada con una parada para el destino indicado.
CREATE OR ALTER PROCEDURE dbo.sp_test_ruta
    @fecha        DATE,
    @id_vehiculo  INT,
    @id_conductor INT,
    @id_destino   INT,
    @id_ruta      INT = NULL OUTPUT,
    @id_entrega   INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_planificar_ruta @fecha = @fecha, @id_vehiculo = @id_vehiculo, @id_conductor = @id_conductor, @id_ruta = @id_ruta OUTPUT;
    EXEC dbo.sp_agregar_parada @id_ruta = @id_ruta, @id_destino = @id_destino, @id_entrega = @id_entrega OUTPUT;
END;
GO

/* =====================================================================
   A. VERIFICACIÓN DE LA CARGA E INDICADORES
   ===================================================================== */

DECLARE @r TABLE (prueba VARCHAR(120), esperado VARCHAR(60), obtenido VARCHAR(400), estado VARCHAR(10));

-- A1. Cantidad de filas por tabla
INSERT INTO @r
SELECT 'A1 Filas en ' + f.tabla, CAST(f.esperado AS VARCHAR(10)), CAST(c.filas AS VARCHAR(10)),
       CASE WHEN c.filas = f.esperado THEN 'OK' ELSE 'DIFERENCIA' END
FROM (VALUES ('EmpresaCliente', 6),
        ('Destino', 10),
        ('Producto', 16),
        ('ZonaAlmacenamiento', 4),
        ('Lote', 25),
        ('Pedido', 62),
        ('DetallePedido', 113),
        ('Operario', 6),
        ('Picking', 118),
        ('Caja', 88),
        ('ContenidoCaja', 119),
        ('Vehiculo', 4),
        ('Conductor', 4),
        ('Ruta', 34),
        ('Entrega', 52),
        ('CargaDespacho', 91),
        ('Incidencia', 14)) f (tabla, esperado)
JOIN (
    SELECT 'EmpresaCliente' AS tabla, COUNT(*) AS filas FROM dbo.EmpresaCliente
    UNION ALL SELECT 'Destino' AS tabla, COUNT(*) AS filas FROM dbo.Destino
    UNION ALL SELECT 'Producto' AS tabla, COUNT(*) AS filas FROM dbo.Producto
    UNION ALL SELECT 'ZonaAlmacenamiento' AS tabla, COUNT(*) AS filas FROM dbo.ZonaAlmacenamiento
    UNION ALL SELECT 'Lote' AS tabla, COUNT(*) AS filas FROM dbo.Lote
    UNION ALL SELECT 'Pedido' AS tabla, COUNT(*) AS filas FROM dbo.Pedido
    UNION ALL SELECT 'DetallePedido' AS tabla, COUNT(*) AS filas FROM dbo.DetallePedido
    UNION ALL SELECT 'Operario' AS tabla, COUNT(*) AS filas FROM dbo.Operario
    UNION ALL SELECT 'Picking' AS tabla, COUNT(*) AS filas FROM dbo.Picking
    UNION ALL SELECT 'Caja' AS tabla, COUNT(*) AS filas FROM dbo.Caja
    UNION ALL SELECT 'ContenidoCaja' AS tabla, COUNT(*) AS filas FROM dbo.ContenidoCaja
    UNION ALL SELECT 'Vehiculo' AS tabla, COUNT(*) AS filas FROM dbo.Vehiculo
    UNION ALL SELECT 'Conductor' AS tabla, COUNT(*) AS filas FROM dbo.Conductor
    UNION ALL SELECT 'Ruta' AS tabla, COUNT(*) AS filas FROM dbo.Ruta
    UNION ALL SELECT 'Entrega' AS tabla, COUNT(*) AS filas FROM dbo.Entrega
    UNION ALL SELECT 'CargaDespacho' AS tabla, COUNT(*) AS filas FROM dbo.CargaDespacho
    UNION ALL SELECT 'Incidencia' AS tabla, COUNT(*) AS filas FROM dbo.Incidencia
) c ON c.tabla = f.tabla;

-- A2. Consistencia del stock: saldo = ingresado - confirmado (RN8)
DECLARE @inconsistentes INT = (
    SELECT COUNT(*) FROM dbo.Lote l
    WHERE l.stock_actual <> l.cantidad_ingreso - ISNULL((
        SELECT SUM(p.cantidad) FROM dbo.Picking p WHERE p.id_lote = l.id_lote AND p.estado = 'CONFIRMADO'), 0));
INSERT INTO @r VALUES ('A2 Lotes con stock inconsistente', '0', CAST(@inconsistentes AS VARCHAR(10)),
                       CASE WHEN @inconsistentes = 0 THEN 'OK' ELSE 'DIFERENCIA' END);

-- A3. Indicadores
DECLARE @k1 DECIMAL(5,1), @k2 DECIMAL(5,1), @k3 DECIMAL(5,1);
SELECT @k1 = CAST(100.0 * SUM(CASE WHEN cumplimiento = 'A_TIEMPO' THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,1))
FROM dbo.fn_cumplimiento_pedidos('2026-10-30');
SELECT @k2 = CAST(100.0 * SUM(CASE WHEN fecha_vencimiento <= DATEADD(DAY, 90, '2026-10-30') THEN stock_actual ELSE 0 END)
                  / SUM(stock_actual) AS DECIMAL(5,1))
FROM dbo.vw_StockLote WHERE estado_lote = 'HABILITADO' AND fecha_vencimiento > '2026-10-30';
SELECT @k3 = CAST(100.0 * SUM(CASE WHEN estado = 'BLOQUEADO' THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,1))
FROM dbo.Picking WHERE estado IN ('CONFIRMADO','BLOQUEADO');

INSERT INTO @r VALUES
    ('A3 K1 % pedidos entregados a tiempo', '92.9', CAST(@k1 AS VARCHAR(10)), CASE WHEN @k1 = 92.9 THEN 'OK' ELSE 'DIFERENCIA' END),
    ('A3 K2 % stock próximo a vencer (90 días)', '4.0', CAST(@k2 AS VARCHAR(10)), CASE WHEN @k2 = 4.0 THEN 'OK' ELSE 'DIFERENCIA' END),
    ('A3 K3 % picking bloqueado', '6.0', CAST(@k3 AS VARCHAR(10)), CASE WHEN @k3 = 6.0 THEN 'OK' ELSE 'DIFERENCIA' END);

-- A4. Estados de pedido mantenidos por el trigger T4
DECLARE @entregados INT = (SELECT COUNT(*) FROM dbo.Pedido WHERE estado = 'ENTREGADO');
DECLARE @despachados INT = (SELECT COUNT(*) FROM dbo.Pedido WHERE estado = 'DESPACHADO');
INSERT INTO @r VALUES
    ('A4 Pedidos ENTREGADO', '56', CAST(@entregados AS VARCHAR(10)), CASE WHEN @entregados = 56 THEN 'OK' ELSE 'DIFERENCIA' END),
    ('A4 Pedidos DESPACHADO', '2', CAST(@despachados AS VARCHAR(10)), CASE WHEN @despachados = 2 THEN 'OK' ELSE 'DIFERENCIA' END);

-- A5. Trazabilidad del lote bloqueado: destinos que lo recibieron
DECLARE @dest INT = (SELECT COUNT(DISTINCT destino) FROM dbo.fn_trazabilidad_lote(
                        (SELECT id_lote FROM dbo.Lote WHERE nro_lote = 'TZ25B07')) WHERE resultado = 'RECIBIDA');
INSERT INTO @r VALUES ('A5 Destinos alcanzados por el lote TZ25B07', '3', CAST(@dest AS VARCHAR(10)),
                       CASE WHEN @dest = 3 THEN 'OK' ELSE 'DIFERENCIA' END);

INSERT INTO #resultados (prueba, esperado, obtenido, estado) SELECT * FROM @r;
GO

/* =====================================================================
   B. CIRCUITO COMPLETO (se revierte al final)
   ===================================================================== */

DECLARE @r TABLE (prueba VARCHAR(120), esperado VARCHAR(60), obtenido VARCHAR(400), estado VARCHAR(10));
DECLARE @id_pedido INT, @id_lote_fefo INT, @id_lote_asignado INT, @stock_antes INT, @stock_despues INT,
        @id_picking INT, @nro VARCHAR(30), @cant INT, @res VARCHAR(10), @id_caja INT,
        @id_ruta INT, @id_entrega INT, @id_carga INT, @estado_pedido VARCHAR(12), @traz INT;

BEGIN TRY
    BEGIN TRANSACTION;

    -- 1. Recepción electrónica del pedido (Bayer -> Farmacia Del Centro)
    INSERT INTO dbo.Pedido (id_empresa, nro_orden, id_destino, fecha_recepcion, fecha_solicitada, estado)
    VALUES (1, 'BAY-PRUEBA-01', 1, '2026-11-03T09:00:00', '2026-11-04', 'RECIBIDO');
    SET @id_pedido = SCOPE_IDENTITY();
    INSERT INTO dbo.DetallePedido (id_pedido, id_producto, cantidad) VALUES (@id_pedido, 1, 50);

    -- 2. Validación y fecha comprometida
    EXEC dbo.sp_validar_pedido @id_pedido = @id_pedido;

    -- 3. Lote que debería elegir FEFO, calculado antes de asignar
    SELECT TOP (1) @id_lote_fefo = v.id_lote
    FROM dbo.vw_StockLote v
    JOIN dbo.Lote l ON l.id_lote = v.id_lote
    WHERE l.id_producto = 1 AND v.estado_lote = 'HABILITADO' AND v.fecha_vencimiento > '2026-11-03' AND v.stock_disponible > 0
    ORDER BY v.fecha_vencimiento, l.fecha_ingreso, l.id_lote;

    EXEC dbo.sp_asignar_picking @id_pedido = @id_pedido, @id_producto = 1, @id_operario = 2,
                                @fecha_hora = '2026-11-03T10:00:00';

    SELECT TOP (1) @id_picking = p.id_picking, @id_lote_asignado = p.id_lote, @nro = l.nro_lote, @cant = p.cantidad
    FROM dbo.Picking p JOIN dbo.Lote l ON l.id_lote = p.id_lote
    WHERE p.id_pedido = @id_pedido ORDER BY p.id_picking;

    INSERT INTO @r VALUES ('B1 FEFO asigna el lote vigente de vencimiento más próximo', 'lote ' + CAST(@id_lote_fefo AS VARCHAR(10)),
                           'lote ' + CAST(@id_lote_asignado AS VARCHAR(10)),
                           CASE WHEN @id_lote_fefo = @id_lote_asignado THEN 'OK' ELSE 'DIFERENCIA' END);

    -- 4. Confirmación por escaneo y descuento de stock
    SELECT @stock_antes = stock_actual FROM dbo.Lote WHERE id_lote = @id_lote_asignado;
    EXEC dbo.sp_confirmar_picking @id_picking = @id_picking, @nro_lote_escaneado = @nro, @cantidad_escaneada = @cant,
                                  @fecha_hora = '2026-11-03T10:20:00', @resultado = @res OUTPUT;
    SELECT @stock_despues = stock_actual FROM dbo.Lote WHERE id_lote = @id_lote_asignado;

    INSERT INTO @r VALUES ('B2 Confirmación descuenta el stock una vez', CAST(@stock_antes - @cant AS VARCHAR(10)),
                           @res + ', stock ' + CAST(@stock_despues AS VARCHAR(10)),
                           CASE WHEN @res = 'CONFIRMADO' AND @stock_despues = @stock_antes - @cant THEN 'OK' ELSE 'DIFERENCIA' END);

    -- 5. Empaque en una caja del destino (se reparte en dos cajas: 30 + 20)
    DECLARE @id_caja2 INT;
    EXEC dbo.sp_crear_caja @id_destino = 1, @codigo_qr = 'AND-MVA-2026-PRUEBA1', @codigo_barras = '7790000099991',
                           @fecha_hora = '2026-11-03T15:00:00', @id_caja = @id_caja OUTPUT;
    EXEC dbo.sp_crear_caja @id_destino = 1, @codigo_qr = 'AND-MVA-2026-PRUEBA2', @codigo_barras = '7790000099992',
                           @fecha_hora = '2026-11-03T15:00:00', @id_caja = @id_caja2 OUTPUT;
    EXEC dbo.sp_empacar @id_caja = @id_caja,  @id_picking = @id_picking, @cantidad = 30;
    EXEC dbo.sp_empacar @id_caja = @id_caja2, @id_picking = @id_picking, @cantidad = 20;

    INSERT INTO @r SELECT 'B3 Un picking se reparte en dos cajas', '2 cajas / 50 u.',
                          CAST(COUNT(*) AS VARCHAR(10)) + ' cajas / ' + CAST(SUM(cantidad) AS VARCHAR(10)) + ' u.',
                          CASE WHEN COUNT(*) = 2 AND SUM(cantidad) = 50 THEN 'OK' ELSE 'DIFERENCIA' END
                   FROM dbo.ContenidoCaja WHERE id_picking = @id_picking;

    -- 6. Ruta, carga, salida y recepción
    DECLARE @id_carga2 INT;
    EXEC dbo.sp_planificar_ruta @fecha = '2026-11-04', @id_vehiculo = 3, @id_conductor = 1, @id_ruta = @id_ruta OUTPUT;
    EXEC dbo.sp_agregar_parada @id_ruta = @id_ruta, @id_destino = 1, @id_entrega = @id_entrega OUTPUT;
    EXEC dbo.sp_cargar_caja @id_caja = @id_caja,  @id_entrega = @id_entrega, @fecha_hora = '2026-11-03T18:00:00', @id_carga = @id_carga OUTPUT;
    EXEC dbo.sp_cargar_caja @id_caja = @id_caja2, @id_entrega = @id_entrega, @fecha_hora = '2026-11-03T18:00:00', @id_carga = @id_carga2 OUTPUT;

    SELECT @estado_pedido = estado FROM dbo.Pedido WHERE id_pedido = @id_pedido;
    INSERT INTO @r VALUES ('B4 Al cargar, el trigger pasa el pedido a DESPACHADO', 'DESPACHADO', @estado_pedido,
                           CASE WHEN @estado_pedido = 'DESPACHADO' THEN 'OK' ELSE 'DIFERENCIA' END);

    EXEC dbo.sp_iniciar_ruta @id_ruta = @id_ruta, @hora_salida = '2026-11-04T08:00:00';
    EXEC dbo.sp_registrar_recepcion @id_carga = @id_carga,  @resultado = 'RECIBIDA', @fecha_hora = '2026-11-04T09:10:00';
    EXEC dbo.sp_registrar_recepcion @id_carga = @id_carga2, @resultado = 'RECIBIDA', @fecha_hora = '2026-11-04T09:12:00';
    EXEC dbo.sp_finalizar_ruta @id_ruta = @id_ruta, @hora_regreso = '2026-11-04T15:30:00';

    SELECT @estado_pedido = estado FROM dbo.Pedido WHERE id_pedido = @id_pedido;
    INSERT INTO @r VALUES ('B5 Con todo recibido, el pedido pasa a ENTREGADO', 'ENTREGADO', @estado_pedido,
                           CASE WHEN @estado_pedido = 'ENTREGADO' THEN 'OK' ELSE 'DIFERENCIA' END);

    SELECT @traz = COUNT(*) FROM dbo.fn_trazabilidad_lote(@id_lote_asignado)
    WHERE nro_orden = 'BAY-PRUEBA-01' AND resultado = 'RECIBIDA';
    INSERT INTO @r VALUES ('B6 La trazabilidad del lote muestra las dos cajas recibidas', '2', CAST(@traz AS VARCHAR(10)),
                           CASE WHEN @traz = 2 THEN 'OK' ELSE 'DIFERENCIA' END);

    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    INSERT INTO @r VALUES ('B  Circuito completo', 'sin errores', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(), 'DIFERENCIA');
END CATCH;

INSERT INTO #resultados (prueba, esperado, obtenido, estado) SELECT * FROM @r;
GO

/* =====================================================================
   C. SITUACIONES DE ERROR Y REGLAS DEL NEGOCIO
   Cada caso prepara sus datos, ejecuta la operación inválida y verifica
   que el motor la rechace con el error esperado.
   ===================================================================== */

DECLARE @r TABLE (prueba VARCHAR(120), esperado VARCHAR(60), obtenido VARCHAR(400), estado VARCHAR(10));
DECLARE @p INT, @pk INT, @cj INT, @pk2 INT, @cj2 INT, @ru INT, @en INT, @ca INT, @res VARCHAR(10), @lote INT, @prod INT,
        @n INT, @s1 INT, @s2 INT;

-- C1. Ingreso de un lote en una zona incompatible (vacuna en zona ambiente)
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_ingresar_lote @id_producto = 16, @nro_lote = 'FLU-TEST', @fecha_vencimiento = '2027-12-31', @id_zona = 1,
                              @cantidad = 100, @fecha_ingreso = '2026-11-02T08:00:00';
    ROLLBACK; INSERT INTO @r VALUES ('C1 Lote en zona incompatible (RN3)', '50002', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C1 Lote en zona incompatible (RN3)', '50002', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 50002 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C2. Ingreso de un lote ya vencido
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_ingresar_lote @id_producto = 1, @nro_lote = 'IBU-VENC', @fecha_vencimiento = '2026-10-01', @id_zona = 1,
                              @cantidad = 100, @fecha_ingreso = '2026-11-02T08:00:00';
    ROLLBACK; INSERT INTO @r VALUES ('C2 Ingreso de lote vencido', '50003', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C2 Ingreso de lote vencido', '50003', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 50003 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C3. FEFO no asigna lotes vencidos ni bloqueados (Amoxicilina: AMX2404 vencido
--     con stock; Trastuzumab: TZ25B07 bloqueado)
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_test_preparar @id_producto = 10, @cantidad = 10, @id_destino = 6, @fecha = '2026-11-02T09:00:00',
                              @confirmar = 0, @crear_caja = 0, @id_picking = @pk OUTPUT;
    SELECT @res = l.nro_lote FROM dbo.Picking p JOIN dbo.Lote l ON l.id_lote = p.id_lote WHERE p.id_picking = @pk;
    INSERT INTO @r VALUES ('C3 FEFO excluye el lote vencido AMX2404', 'otro lote', @res, CASE WHEN @res <> 'AMX2404' THEN 'OK' ELSE 'DIFERENCIA' END);
    EXEC dbo.sp_test_preparar @id_producto = 4, @cantidad = 5, @id_destino = 3, @fecha = '2026-11-02T09:00:00',
                              @confirmar = 0, @crear_caja = 0, @id_picking = @pk OUTPUT;
    SELECT @res = l.nro_lote FROM dbo.Picking p JOIN dbo.Lote l ON l.id_lote = p.id_lote WHERE p.id_picking = @pk;
    INSERT INTO @r VALUES ('C3 FEFO excluye el lote bloqueado TZ25B07', 'otro lote', @res, CASE WHEN @res <> 'TZ25B07' THEN 'OK' ELSE 'DIFERENCIA' END);
    ROLLBACK;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C3 FEFO excluye vencidos y bloqueados', 'sin errores', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(), 'DIFERENCIA');
END CATCH;

-- C4. Lote que vence entre la asignación y la confirmación: el picking queda
--     BLOQUEADO por CONDICION y el stock no cambia
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_ingresar_lote @id_producto = 1, @nro_lote = 'IBU-CORTO', @fecha_vencimiento = '2026-11-10', @id_zona = 1,
                              @cantidad = 100, @fecha_ingreso = '2026-11-02T08:00:00', @id_lote = @lote OUTPUT;
    EXEC dbo.sp_test_preparar @id_producto = 1, @cantidad = 10, @id_destino = 1, @fecha = '2026-11-09T09:00:00',
                              @confirmar = 0, @crear_caja = 0, @id_picking = @pk OUTPUT;
    EXEC dbo.sp_confirmar_picking @id_picking = @pk, @nro_lote_escaneado = 'IBU-CORTO', @cantidad_escaneada = 10,
                                  @fecha_hora = '2026-11-10T08:00:00', @resultado = @res OUTPUT;
    SELECT @s1 = stock_actual FROM dbo.Lote WHERE id_lote = @lote;
    SELECT @s2 = id_lote FROM dbo.Picking WHERE id_picking = @pk;
    INSERT INTO @r VALUES ('C4 Confirmar con lote vencido: bloquea sin descontar', 'BLOQUEADO, stock 100',
                           @res + ', stock ' + CAST(@s1 AS VARCHAR(10)) + CASE WHEN @s2 = @lote THEN ' (lote IBU-CORTO)' ELSE ' (otro lote)' END,
                           CASE WHEN @res = 'BLOQUEADO' AND @s1 = 100 AND @s2 = @lote THEN 'OK' ELSE 'DIFERENCIA' END);
    ROLLBACK;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C4 Confirmar con lote vencido', 'BLOQUEADO', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(), 'DIFERENCIA');
END CATCH;

-- C5. Falta de stock: asignación parcial y luego error al no quedar disponible
BEGIN TRY
    BEGIN TRANSACTION;
    INSERT INTO dbo.Producto (codigo, nombre, id_empresa, temp_min, temp_max, cadena_frio)
    VALUES ('MED-TEST', 'Producto de prueba', 1, 15.0, 30.0, 0);
    SET @prod = SCOPE_IDENTITY();
    EXEC dbo.sp_ingresar_lote @id_producto = @prod, @nro_lote = 'TEST-01', @fecha_vencimiento = '2027-12-31', @id_zona = 1,
                              @cantidad = 10, @fecha_ingreso = '2026-11-02T08:00:00';
    EXEC dbo.sp_test_preparar @id_producto = @prod, @cantidad = 30, @id_destino = 1, @fecha = '2026-11-02T09:00:00',
                              @confirmar = 0, @crear_caja = 0, @id_pedido = @p OUTPUT;
    SELECT @n = SUM(cantidad) FROM dbo.Picking WHERE id_pedido = @p;
    INSERT INTO @r VALUES ('C5 Stock insuficiente: asignación parcial', '10 de 30', CAST(@n AS VARCHAR(10)) + ' de 30',
                           CASE WHEN @n = 10 THEN 'OK' ELSE 'DIFERENCIA' END);
    EXEC dbo.sp_asignar_picking @id_pedido = @p, @id_producto = @prod, @id_operario = 1, @fecha_hora = '2026-11-02T09:30:00', @mostrar = 0;
    ROLLBACK; INSERT INTO @r VALUES ('C5 Sin stock disponible para completar', '50024', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C5 Sin stock disponible para completar', '50024', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 50024 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C6. Picking bloqueado por lote escaneado incorrecto: no descuenta stock y no puede empacarse
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_test_preparar @id_producto = 2, @cantidad = 10, @id_destino = 1, @fecha = '2026-11-02T09:00:00',
                              @confirmar = 0, @crear_caja = 1, @empacar = 0, @id_picking = @pk OUTPUT, @id_caja = @cj OUTPUT;
    SELECT @lote = id_lote FROM dbo.Picking WHERE id_picking = @pk;
    SELECT @s1 = stock_actual FROM dbo.Lote WHERE id_lote = @lote;
    EXEC dbo.sp_confirmar_picking @id_picking = @pk, @nro_lote_escaneado = 'LOTE-EQUIVOCADO', @cantidad_escaneada = 10,
                                  @fecha_hora = '2026-11-02T09:20:00', @resultado = @res OUTPUT;
    SELECT @s2 = stock_actual FROM dbo.Lote WHERE id_lote = @lote;
    DECLARE @motivo VARCHAR(10) = (SELECT motivo_bloqueo FROM dbo.Picking WHERE id_picking = @pk);
    INSERT INTO @r VALUES ('C6 Escaneo de lote incorrecto: BLOQUEADO sin descontar', 'BLOQUEADO / LOTE',
                           @res + ' / ' + ISNULL(@motivo, '-') + ', stock sin cambio: ' + CASE WHEN @s1 = @s2 THEN 'sí' ELSE 'no' END,
                           CASE WHEN @res = 'BLOQUEADO' AND @motivo = 'LOTE' AND @s1 = @s2 THEN 'OK' ELSE 'DIFERENCIA' END);
    EXEC dbo.sp_empacar @id_caja = @cj, @id_picking = @pk, @cantidad = 10;
    ROLLBACK; INSERT INTO @r VALUES ('C6 Empacar un picking bloqueado (RN9)', '50112', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C6 Empacar un picking bloqueado (RN9)', '50112', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 50112 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C7. Confirmar dos veces el mismo picking (descuento duplicado)
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_test_preparar @id_producto = 2, @cantidad = 10, @id_destino = 1, @fecha = '2026-11-02T09:00:00',
                              @crear_caja = 0, @id_picking = @pk OUTPUT;
    SELECT @res = l.nro_lote FROM dbo.Picking p JOIN dbo.Lote l ON l.id_lote = p.id_lote WHERE p.id_picking = @pk;
    EXEC dbo.sp_confirmar_picking @id_picking = @pk, @nro_lote_escaneado = @res, @cantidad_escaneada = 10, @fecha_hora = '2026-11-02T10:00:00';
    ROLLBACK; INSERT INTO @r VALUES ('C7 Confirmación repetida (RN8)', '50031', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C7 Confirmación repetida (RN8)', '50031', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 50031 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C8. Modificar a mano un picking confirmado (trigger T1)
BEGIN TRY
    BEGIN TRANSACTION;
    UPDATE dbo.Picking SET cantidad = cantidad + 1
    WHERE id_picking = (SELECT MIN(id_picking) FROM dbo.Picking WHERE estado = 'CONFIRMADO');
    ROLLBACK; INSERT INTO @r VALUES ('C8 Modificar un picking confirmado (T1)', '50101', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C8 Modificar un picking confirmado (T1)', '50101', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 50101 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C9. Empacar más unidades que las confirmadas
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_test_preparar @id_producto = 2, @cantidad = 10, @id_destino = 1, @fecha = '2026-11-02T09:00:00',
                              @empacar = 0, @id_picking = @pk OUTPUT, @id_caja = @cj OUTPUT;
    EXEC dbo.sp_empacar @id_caja = @cj, @id_picking = @pk, @cantidad = 11;
    ROLLBACK; INSERT INTO @r VALUES ('C9 Empacar más que lo confirmado (RN9)', '50113', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C9 Empacar más que lo confirmado (RN9)', '50113', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 50113 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C10. Empacar en una caja de otro destino
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_test_preparar @id_producto = 2, @cantidad = 10, @id_destino = 1, @fecha = '2026-11-02T09:00:00',
                              @crear_caja = 0, @id_picking = @pk OUTPUT;
    EXEC dbo.sp_crear_caja @id_destino = 2, @codigo_qr = 'TST-QR-DEST', @codigo_barras = 'TST-CB-DEST', @id_caja = @cj OUTPUT;
    EXEC dbo.sp_empacar @id_caja = @cj, @id_picking = @pk, @cantidad = 10;
    ROLLBACK; INSERT INTO @r VALUES ('C10 Empaque con destino incompatible (RN10)', '50114', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C10 Empaque con destino incompatible (RN10)', '50114', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 50114 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C11. Mezclar cadena de frío con productos de ambiente en la misma caja
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_test_preparar @id_producto = 1, @cantidad = 10, @id_destino = 1, @fecha = '2026-11-02T09:00:00',
                              @id_caja = @cj OUTPUT;
    EXEC dbo.sp_test_preparar @id_producto = 16, @cantidad = 5, @id_destino = 1, @fecha = '2026-11-02T09:00:00',
                              @crear_caja = 0, @id_picking = @pk2 OUTPUT;
    EXEC dbo.sp_empacar @id_caja = @cj, @id_picking = @pk2, @cantidad = 5;
    ROLLBACK; INSERT INTO @r VALUES ('C11 Conservación incompatible en la caja (RN11)', '50115', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C11 Conservación incompatible en la caja (RN11)', '50115', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 50115 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C12. Caja con cadena de frío en un vehículo no refrigerado
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_test_preparar @id_producto = 16, @cantidad = 5, @id_destino = 1, @fecha = '2026-11-02T09:00:00',
                              @id_caja = @cj OUTPUT;
    EXEC dbo.sp_test_ruta @fecha = '2026-11-04', @id_vehiculo = 3, @id_conductor = 1, @id_destino = 1, @id_entrega = @en OUTPUT;
    EXEC dbo.sp_cargar_caja @id_caja = @cj, @id_entrega = @en, @fecha_hora = '2026-11-03T18:00:00';
    ROLLBACK; INSERT INTO @r VALUES ('C12 Vehículo no refrigerado para cadena de frío (RN13)', '50124', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C12 Vehículo no refrigerado para cadena de frío (RN13)', '50124', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 50124 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C13. Cargar una caja en una parada de otro destino
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_test_preparar @id_producto = 1, @cantidad = 10, @id_destino = 1, @fecha = '2026-11-02T09:00:00',
                              @id_caja = @cj OUTPUT;
    EXEC dbo.sp_test_ruta @fecha = '2026-11-04', @id_vehiculo = 3, @id_conductor = 1, @id_destino = 2, @id_entrega = @en OUTPUT;
    EXEC dbo.sp_cargar_caja @id_caja = @cj, @id_entrega = @en, @fecha_hora = '2026-11-03T18:00:00';
    ROLLBACK; INSERT INTO @r VALUES ('C13 Carga en parada de otro destino (RN13)', '50123', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C13 Carga en parada de otro destino (RN13)', '50123', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 50123 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C14. Entrega rechazada y reprogramación: se conserva el intento anterior
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_test_preparar @id_producto = 1, @cantidad = 10, @id_destino = 1, @fecha = '2026-11-02T09:00:00',
                              @id_caja = @cj OUTPUT;
    EXEC dbo.sp_test_ruta @fecha = '2026-11-04', @id_vehiculo = 3, @id_conductor = 1, @id_destino = 1, @id_ruta = @ru OUTPUT, @id_entrega = @en OUTPUT;
    EXEC dbo.sp_cargar_caja @id_caja = @cj, @id_entrega = @en, @fecha_hora = '2026-11-03T18:00:00', @id_carga = @ca OUTPUT;
    EXEC dbo.sp_iniciar_ruta @id_ruta = @ru, @hora_salida = '2026-11-04T08:00:00';
    EXEC dbo.sp_registrar_recepcion @id_carga = @ca, @resultado = 'RECHAZADA', @fecha_hora = '2026-11-04T09:30:00',
                                    @motivo_rechazo = 'Destino cerrado en el horario de entrega.';
    EXEC dbo.sp_test_ruta @fecha = '2026-11-05', @id_vehiculo = 3, @id_conductor = 1, @id_destino = 1, @id_entrega = @en OUTPUT;
    EXEC dbo.sp_cargar_caja @id_caja = @cj, @id_entrega = @en, @fecha_hora = '2026-11-04T17:00:00';
    SELECT @n = COUNT(*), @s1 = SUM(CASE WHEN resultado = 'RECHAZADA' THEN 1 ELSE 0 END) FROM dbo.CargaDespacho WHERE id_caja = @cj;
    SELECT @s2 = COUNT(*) FROM dbo.Incidencia WHERE id_carga = @ca;
    INSERT INTO @r VALUES ('C14 Rechazo con incidencia y reprogramación con historial (RN14)', '2 cargas, 1 rechazada, 1 incidencia',
                           CAST(@n AS VARCHAR(5)) + ' cargas, ' + CAST(@s1 AS VARCHAR(5)) + ' rechazada, ' + CAST(@s2 AS VARCHAR(5)) + ' incidencia',
                           CASE WHEN @n = 2 AND @s1 = 1 AND @s2 = 1 THEN 'OK' ELSE 'DIFERENCIA' END);
    EXEC dbo.sp_cargar_caja @id_caja = @cj, @id_entrega = @en, @fecha_hora = '2026-11-04T17:30:00';
    ROLLBACK; INSERT INTO @r VALUES ('C14 Segunda carga activa de la misma caja (RN14)', '50051', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C14 Segunda carga activa de la misma caja (RN14)', '50051', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 50051 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C15. Recepción de una caja de cadena de frío sin temperatura
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_test_preparar @id_producto = 16, @cantidad = 5, @id_destino = 1, @fecha = '2026-11-02T09:00:00',
                              @id_caja = @cj OUTPUT;
    EXEC dbo.sp_test_ruta @fecha = '2026-11-04', @id_vehiculo = 1, @id_conductor = 1, @id_destino = 1, @id_entrega = @en OUTPUT;
    EXEC dbo.sp_cargar_caja @id_caja = @cj, @id_entrega = @en, @fecha_hora = '2026-11-03T18:00:00', @id_carga = @ca OUTPUT;
    EXEC dbo.sp_registrar_recepcion @id_carga = @ca, @resultado = 'RECIBIDA', @fecha_hora = '2026-11-04T09:30:00';
    ROLLBACK; INSERT INTO @r VALUES ('C15 Recepción de caja fría sin temperatura (RN15)', '50062', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C15 Recepción de caja fría sin temperatura (RN15)', '50062', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 50062 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C16. Contenido de una caja ya cargada
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_test_preparar @id_producto = 1, @cantidad = 10, @id_destino = 1, @fecha = '2026-11-02T09:00:00',
                              @id_caja = @cj OUTPUT;
    EXEC dbo.sp_test_ruta @fecha = '2026-11-04', @id_vehiculo = 3, @id_conductor = 1, @id_destino = 1, @id_entrega = @en OUTPUT;
    EXEC dbo.sp_cargar_caja @id_caja = @cj, @id_entrega = @en, @fecha_hora = '2026-11-03T18:00:00';
    EXEC dbo.sp_test_preparar @id_producto = 2, @cantidad = 10, @id_destino = 1, @fecha = '2026-11-02T10:00:00',
                              @crear_caja = 0, @id_picking = @pk2 OUTPUT;
    EXEC dbo.sp_empacar @id_caja = @cj, @id_picking = @pk2, @cantidad = 10;
    ROLLBACK; INSERT INTO @r VALUES ('C16 Modificar el contenido de una caja cargada', '50111', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C16 Modificar el contenido de una caja cargada', '50111', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 50111 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C17. Dos rutas del mismo vehículo en la misma fecha
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_planificar_ruta @fecha = '2026-11-04', @id_vehiculo = 3, @id_conductor = 1;
    EXEC dbo.sp_planificar_ruta @fecha = '2026-11-04', @id_vehiculo = 3, @id_conductor = 2;
    ROLLBACK; INSERT INTO @r VALUES ('C17 Vehículo con dos rutas el mismo día (RN16)', '2627', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C17 Vehículo con dos rutas el mismo día (RN16)', '2627', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 2627 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C18. Incidencia con dos referencias (arco exclusivo)
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_registrar_incidencia @etapa = 'PEDIDO', @descripcion = 'Prueba de arco', @id_pedido = 1, @id_picking = 1;
    ROLLBACK; INSERT INTO @r VALUES ('C18 Incidencia con dos referencias (RN17)', '547', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C18 Incidencia con dos referencias (RN17)', '547', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 547 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C19. Stock negativo por actualización directa
BEGIN TRY
    BEGIN TRANSACTION;
    UPDATE dbo.Lote SET stock_actual = -1 WHERE id_lote = 1;
    ROLLBACK; INSERT INTO @r VALUES ('C19 Stock negativo (RN8)', '547', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C19 Stock negativo (RN8)', '547', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 547 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C20. Orden duplicada de un mismo cliente
BEGIN TRY
    BEGIN TRANSACTION;
    INSERT INTO dbo.Pedido (id_empresa, nro_orden, id_destino, fecha_recepcion, fecha_solicitada)
    SELECT id_empresa, nro_orden, id_destino, '2026-11-02T09:00:00', '2026-11-03' FROM dbo.Pedido WHERE id_pedido = 1;
    ROLLBACK; INSERT INTO @r VALUES ('C20 Orden duplicada del mismo cliente (RD2)', '2627', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C20 Orden duplicada del mismo cliente (RD2)', '2627', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 2627 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

-- C21. Bloqueo de un lote por alerta sanitaria (sp_bloquear_lote): el lote
--      queda BLOQUEADO, sus asignaciones pendientes se bloquean con una
--      incidencia y FEFO deja de asignarlo
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_test_preparar @id_producto = 2, @cantidad = 10, @id_destino = 1, @fecha = '2026-11-02T09:00:00',
                              @confirmar = 0, @crear_caja = 0, @id_pedido = @p OUTPUT, @id_picking = @pk OUTPUT;
    SELECT @lote = id_lote FROM dbo.Picking WHERE id_picking = @pk;
    EXEC dbo.sp_bloquear_lote @id_lote = @lote, @motivo = 'Prueba de alerta sanitaria', @fecha_hora = '2026-11-02T10:00:00';
    SELECT @res = estado FROM dbo.Lote WHERE id_lote = @lote;
    DECLARE @estado_pk VARCHAR(10) = (SELECT estado FROM dbo.Picking WHERE id_picking = @pk);
    SELECT @n = COUNT(*) FROM dbo.Incidencia WHERE id_picking = @pk;
    INSERT INTO @r VALUES ('C21 Bloqueo de lote: lote, asignación e incidencia', 'BLOQUEADO / BLOQUEADO / 1',
                           @res + ' / ' + ISNULL(@estado_pk, '-') + ' / ' + CAST(@n AS VARCHAR(5)),
                           CASE WHEN @res = 'BLOQUEADO' AND @estado_pk = 'BLOQUEADO' AND @n = 1 THEN 'OK' ELSE 'DIFERENCIA' END);
    -- El producto no tiene otro lote con stock: la nueva asignación debe fallar
    EXEC dbo.sp_asignar_picking @id_pedido = @p, @id_producto = 2, @id_operario = 1,
                                @fecha_hora = '2026-11-02T10:30:00', @mostrar = 0;
    ROLLBACK; INSERT INTO @r VALUES ('C21 FEFO no reasigna el lote bloqueado', '50024', 'sin error', 'DIFERENCIA');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    INSERT INTO @r VALUES ('C21 FEFO no reasigna el lote bloqueado', '50024', CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(),
                           CASE WHEN ERROR_NUMBER() = 50024 THEN 'OK' ELSE 'DIFERENCIA' END);
END CATCH;

INSERT INTO #resultados (prueba, esperado, obtenido, estado) SELECT * FROM @r;
GO

/* =====================================================================
   D. SEGURIDAD: comportamiento de cada perfil (EXECUTE AS USER)
   ===================================================================== */

DECLARE @r TABLE (prueba VARCHAR(120), esperado VARCHAR(60), obtenido VARCHAR(400), estado VARCHAR(10));
DECLARE @res VARCHAR(400), @n INT;

-- Operador
EXECUTE AS USER = 'usr_operador_deposito';
BEGIN TRY SELECT @n = COUNT(*) FROM dbo.vw_StockLote; SET @res = 'permitido'; END TRY
BEGIN CATCH SET @res = CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(); END CATCH;
REVERT;
INSERT INTO @r VALUES ('D1 Operador consulta vw_StockLote', 'permitido', @res, CASE WHEN @res = 'permitido' THEN 'OK' ELSE 'DIFERENCIA' END);

EXECUTE AS USER = 'usr_operador_deposito';
BEGIN TRY SELECT @n = COUNT(*) FROM dbo.Lote; SET @res = 'permitido'; END TRY
BEGIN CATCH SET @res = CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(); END CATCH;
REVERT;
INSERT INTO @r VALUES ('D2 Operador consulta la tabla Lote', '229 (denegado)', @res, CASE WHEN @res LIKE '229:%' THEN 'OK' ELSE 'DIFERENCIA' END);

EXECUTE AS USER = 'usr_operador_deposito';
BEGIN TRY BEGIN TRANSACTION; UPDATE dbo.Lote SET stock_actual = stock_actual WHERE id_lote = 1; ROLLBACK; SET @res = 'permitido'; END TRY
BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; SET @res = CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(); END CATCH;
REVERT;
INSERT INTO @r VALUES ('D3 Operador modifica stock en forma directa', '229 (denegado)', @res, CASE WHEN @res LIKE '229:%' THEN 'OK' ELSE 'DIFERENCIA' END);

EXECUTE AS USER = 'usr_operador_deposito';
BEGIN TRY BEGIN TRANSACTION; EXEC dbo.sp_validar_pedido @id_pedido = 1; ROLLBACK; SET @res = 'permitido'; END TRY
BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; SET @res = CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(); END CATCH;
REVERT;
INSERT INTO @r VALUES ('D4 Operador valida un pedido (tarea del supervisor)', '229 (denegado)', @res, CASE WHEN @res LIKE '229:%' THEN 'OK' ELSE 'DIFERENCIA' END);

EXECUTE AS USER = 'usr_operador_deposito';
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC dbo.sp_registrar_incidencia @etapa = 'PEDIDO', @descripcion = 'Prueba de permisos', @id_pedido = 1;
    ROLLBACK; SET @res = 'permitido';
END TRY
BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; SET @res = CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(); END CATCH;
REVERT;
INSERT INTO @r VALUES ('D5 Operador registra una incidencia por procedimiento', 'permitido', @res, CASE WHEN @res = 'permitido' THEN 'OK' ELSE 'DIFERENCIA' END);

-- Supervisor
EXECUTE AS USER = 'usr_supervisor_turno';
BEGIN TRY SELECT @n = COUNT(*) FROM dbo.Lote; SET @res = 'permitido'; END TRY
BEGIN CATCH SET @res = CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(); END CATCH;
REVERT;
INSERT INTO @r VALUES ('D6 Supervisor consulta cualquier tabla', 'permitido', @res, CASE WHEN @res = 'permitido' THEN 'OK' ELSE 'DIFERENCIA' END);

EXECUTE AS USER = 'usr_supervisor_turno';
BEGIN TRY BEGIN TRANSACTION; DELETE FROM dbo.Incidencia WHERE 1 = 0; ROLLBACK; SET @res = 'permitido'; END TRY
BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; SET @res = CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(); END CATCH;
REVERT;
INSERT INTO @r VALUES ('D7 Supervisor elimina registros', '229 (denegado)', @res, CASE WHEN @res LIKE '229:%' THEN 'OK' ELSE 'DIFERENCIA' END);

-- Auditor
EXECUTE AS USER = 'usr_auditor_calidad';
BEGIN TRY SELECT @n = COUNT(*) FROM dbo.fn_trazabilidad_lote(6); SET @res = 'permitido'; END TRY
BEGIN CATCH SET @res = CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(); END CATCH;
REVERT;
INSERT INTO @r VALUES ('D8 Auditor consulta la trazabilidad de un lote', 'permitido', @res, CASE WHEN @res = 'permitido' THEN 'OK' ELSE 'DIFERENCIA' END);

EXECUTE AS USER = 'usr_auditor_calidad';
BEGIN TRY SELECT @n = COUNT(*) FROM dbo.Conductor; SET @res = 'permitido'; END TRY
BEGIN CATCH SET @res = CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(); END CATCH;
REVERT;
INSERT INTO @r VALUES ('D9 Auditor consulta datos personales de conductores', '229 (denegado)', @res, CASE WHEN @res LIKE '229:%' THEN 'OK' ELSE 'DIFERENCIA' END);

EXECUTE AS USER = 'usr_auditor_calidad';
BEGIN TRY BEGIN TRANSACTION; EXEC dbo.sp_asignar_picking @id_pedido = 1, @id_producto = 1, @id_operario = 1; ROLLBACK; SET @res = 'permitido'; END TRY
BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; SET @res = CAST(ERROR_NUMBER() AS VARCHAR(10)) + ': ' + ERROR_MESSAGE(); END CATCH;
REVERT;
INSERT INTO @r VALUES ('D10 Auditor ejecuta una operación', '229 (denegado)', @res, CASE WHEN @res LIKE '229:%' THEN 'OK' ELSE 'DIFERENCIA' END);

INSERT INTO #resultados (prueba, esperado, obtenido, estado) SELECT * FROM @r;
GO

/* =====================================================================
   RESULTADOS
   ===================================================================== */

DROP PROCEDURE IF EXISTS dbo.sp_test_preparar;
DROP PROCEDURE IF EXISTS dbo.sp_test_ruta;
GO

SELECT id, prueba, esperado, obtenido, estado FROM #resultados ORDER BY id;

SELECT COUNT(*) AS pruebas,
       SUM(CASE WHEN estado = 'OK' THEN 1 ELSE 0 END) AS ok,
       SUM(CASE WHEN estado <> 'OK' THEN 1 ELSE 0 END) AS diferencias
FROM #resultados;
GO

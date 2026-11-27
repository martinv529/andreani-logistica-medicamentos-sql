/* =====================================================================
   TP Ingeniería de Datos I - ANDREANI
   Etapa 2 - Script 03: procedimientos almacenados del circuito operativo.

   Todos los procedimientos que modifican más de una fila o tabla usan una
   transacción. Si se los invoca dentro de una transacción externa, trabajan
   con un punto de guardado (SAVE TRANSACTION) para no deshacer el trabajo
   del llamador; si se los invoca solos, abren y cierran su propia transacción.
   Los errores de negocio se informan con THROW (números 50001 a 50099).
   ===================================================================== */

USE AndreaniLogistica;
GO
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO

/* ---------------------------------------------------------------------
   ALMACÉN
   --------------------------------------------------------------------- */

-- RF2 / RN3 / RN8: registra el ingreso de un lote en una zona compatible e
-- inicializa su stock con la cantidad ingresada.
CREATE OR ALTER PROCEDURE dbo.sp_ingresar_lote
    @id_producto        INT,
    @nro_lote           VARCHAR(30),
    @fecha_vencimiento  DATE,
    @id_zona            INT,
    @cantidad           INT,
    @fecha_ingreso      DATETIME2(0) = NULL,
    @id_lote            INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @fecha_ingreso = ISNULL(@fecha_ingreso, SYSDATETIME());

    IF NOT EXISTS (SELECT 1 FROM dbo.Producto WHERE id_producto = @id_producto)
        THROW 50001, 'El producto indicado no existe.', 1;

    IF dbo.fn_zona_compatible(@id_producto, @id_zona) = 0
        THROW 50002, 'La zona de almacenamiento no es compatible con el rango de temperatura del producto (RN3).', 1;

    IF @fecha_vencimiento <= CAST(@fecha_ingreso AS DATE)
        THROW 50003, 'No se puede ingresar un lote vencido o que vence en el día de ingreso.', 1;

    INSERT INTO dbo.Lote (id_producto, nro_lote, fecha_vencimiento, fecha_ingreso, id_zona, cantidad_ingreso, stock_actual, estado)
    VALUES (@id_producto, @nro_lote, @fecha_vencimiento, @fecha_ingreso, @id_zona, @cantidad, @cantidad, 'HABILITADO');

    SET @id_lote = SCOPE_IDENTITY();
END;
GO

-- Bloquea un lote ante una alerta sanitaria: deja de asignarse, las
-- asignaciones pendientes se bloquean y se devuelve su trazabilidad para
-- ejecutar el retiro.
CREATE OR ALTER PROCEDURE dbo.sp_bloquear_lote
    @id_lote    INT,
    @motivo     VARCHAR(250),
    @fecha_hora DATETIME2(0) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @fecha_hora = ISNULL(@fecha_hora, SYSDATETIME());
    DECLARE @tc INT = @@TRANCOUNT;

    IF NOT EXISTS (SELECT 1 FROM dbo.Lote WHERE id_lote = @id_lote)
        THROW 50004, 'El lote indicado no existe.', 1;

    BEGIN TRY
        IF @tc = 0 BEGIN TRANSACTION; ELSE SAVE TRANSACTION sp_bloquear_lote;

        UPDATE dbo.Lote SET estado = 'BLOQUEADO' WHERE id_lote = @id_lote;

        DECLARE @bloqueados TABLE (id_picking INT);

        UPDATE dbo.Picking
        SET estado = 'BLOQUEADO', motivo_bloqueo = 'CONDICION', fecha_hora_resolucion = @fecha_hora
        OUTPUT inserted.id_picking INTO @bloqueados
        WHERE id_lote = @id_lote AND estado = 'ASIGNADO';

        INSERT INTO dbo.Incidencia (etapa, fecha_hora, descripcion, id_picking)
        SELECT 'PICKING', @fecha_hora, LEFT('Asignación bloqueada por bloqueo del lote: ' + @motivo, 300), id_picking
        FROM @bloqueados;

        IF @tc = 0 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @tc = 0 AND XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        ELSE IF @tc > 0 AND XACT_STATE() = 1 ROLLBACK TRANSACTION sp_bloquear_lote;
        THROW;
    END CATCH;

    -- Destinatarios alcanzados por el lote (para el retiro)
    SELECT * FROM dbo.fn_trazabilidad_lote(@id_lote) ORDER BY fecha_hora_picking, id_caja, id_carga;
END;
GO

/* ---------------------------------------------------------------------
   PEDIDOS
   --------------------------------------------------------------------- */

-- RF3: valida un pedido recibido y registra la fecha comprometida
-- (por defecto, la fecha solicitada por el cliente).
CREATE OR ALTER PROCEDURE dbo.sp_validar_pedido
    @id_pedido          INT,
    @fecha_comprometida DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Pedido WHERE id_pedido = @id_pedido AND estado = 'RECIBIDO')
        THROW 50010, 'El pedido no existe o ya fue validado.', 1;

    IF NOT EXISTS (SELECT 1 FROM dbo.DetallePedido WHERE id_pedido = @id_pedido)
        THROW 50011, 'El pedido no tiene líneas de detalle.', 1;

    UPDATE dbo.Pedido
    SET estado = 'VALIDADO',
        fecha_comprometida = ISNULL(@fecha_comprometida, fecha_solicitada)
    WHERE id_pedido = @id_pedido;
END;
GO

/* ---------------------------------------------------------------------
   PICKING
   --------------------------------------------------------------------- */

-- RF4 / RN4 / RN5: asigna lotes a una línea de pedido según FEFO. Elige los
-- lotes habilitados del producto solicitado, no vencidos y con stock
-- disponible, ordenados por vencimiento; si un lote no alcanza, continúa con
-- el siguiente. Si no hay ningún lote utilizable, informa el error.
CREATE OR ALTER PROCEDURE dbo.sp_asignar_picking
    @id_pedido      INT,
    @id_producto    INT,
    @id_operario    INT,
    @fecha_hora     DATETIME2(0) = NULL,
    @mostrar        BIT = 1          -- 0: no devuelve el detalle (uso desde otros scripts)
AS
BEGIN
    SET NOCOUNT ON;
    SET @fecha_hora = ISNULL(@fecha_hora, SYSDATETIME());
    DECLARE @tc INT = @@TRANCOUNT;
    DECLARE @asignados TABLE (id_picking INT, id_lote INT, cantidad INT);

    IF NOT EXISTS (SELECT 1 FROM dbo.Pedido WHERE id_pedido = @id_pedido AND estado IN ('VALIDADO','EN_PICKING'))
        THROW 50020, 'El pedido no existe o no está validado para picking.', 1;

    IF NOT EXISTS (SELECT 1 FROM dbo.DetallePedido WHERE id_pedido = @id_pedido AND id_producto = @id_producto)
        THROW 50021, 'El producto no forma parte del pedido.', 1;

    IF NOT EXISTS (SELECT 1 FROM dbo.Operario WHERE id_operario = @id_operario)
        THROW 50022, 'El operario indicado no existe.', 1;

    BEGIN TRY
        IF @tc = 0 BEGIN TRANSACTION; ELSE SAVE TRANSACTION sp_asignar_picking;

        -- Pendiente = solicitado - confirmado - asignado sin resolver
        DECLARE @pendiente INT;
        SELECT @pendiente = d.cantidad - ISNULL((
                   SELECT SUM(p.cantidad) FROM dbo.Picking p
                   WHERE p.id_pedido = d.id_pedido AND p.id_producto = d.id_producto
                     AND p.estado IN ('CONFIRMADO','ASIGNADO')), 0)
        FROM dbo.DetallePedido d
        WHERE d.id_pedido = @id_pedido AND d.id_producto = @id_producto;

        IF @pendiente <= 0
            THROW 50023, 'La línea de pedido ya está cubierta por pickings confirmados o asignados.', 1;

        DECLARE @id_lote INT, @disponible INT, @cantidad INT;

        WHILE @pendiente > 0
        BEGIN
            SET @id_lote = NULL;

            SELECT TOP (1) @id_lote = l.id_lote, @disponible = dbo.fn_stock_disponible(l.id_lote)
            FROM dbo.Lote l WITH (UPDLOCK, ROWLOCK)
            WHERE l.id_producto = @id_producto                          -- RN4: lote del producto solicitado
              AND l.estado = 'HABILITADO'                               -- RN5: no bloqueado
              AND l.fecha_vencimiento > CAST(@fecha_hora AS DATE)       -- RN5: no vencido
              AND dbo.fn_stock_disponible(l.id_lote) > 0                -- RN5: con stock
            ORDER BY l.fecha_vencimiento, l.fecha_ingreso, l.id_lote;   -- FEFO

            IF @id_lote IS NULL BREAK;

            SET @cantidad = CASE WHEN @disponible < @pendiente THEN @disponible ELSE @pendiente END;

            INSERT INTO dbo.Picking (id_pedido, id_producto, id_lote, id_operario, cantidad, estado, fecha_hora_asignacion)
            OUTPUT inserted.id_picking, inserted.id_lote, inserted.cantidad INTO @asignados
            VALUES (@id_pedido, @id_producto, @id_lote, @id_operario, @cantidad, 'ASIGNADO', @fecha_hora);

            SET @pendiente -= @cantidad;
        END;

        IF NOT EXISTS (SELECT 1 FROM @asignados)
            THROW 50024, 'No hay lotes habilitados, vigentes y con stock disponible para el producto (FEFO).', 1;

        UPDATE dbo.Pedido SET estado = 'EN_PICKING'
        WHERE id_pedido = @id_pedido AND estado = 'VALIDADO';

        IF @tc = 0 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @tc = 0 AND XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        ELSE IF @tc > 0 AND XACT_STATE() = 1 ROLLBACK TRANSACTION sp_asignar_picking;
        THROW;
    END CATCH;

    IF @mostrar = 1
    SELECT a.id_picking, a.id_lote, l.nro_lote, l.fecha_vencimiento, a.cantidad,
           CASE WHEN @pendiente > 0 THEN 'ASIGNACION PARCIAL: faltan ' + CAST(@pendiente AS VARCHAR(10)) + ' unidades'
                ELSE 'LINEA CUBIERTA' END AS observacion
    FROM @asignados a
    JOIN dbo.Lote l ON l.id_lote = a.id_lote;
END;
GO

-- RF5 / RN6 / RN7 / RN8: confirma por escaneo un picking asignado.
-- Si el lote, la cantidad o la condición escaneados no coinciden, o si el
-- lote está bloqueado o vencido, el picking queda BLOQUEADO con su motivo y
-- no modifica el stock. Si coincide, descuenta el stock una sola vez.
CREATE OR ALTER PROCEDURE dbo.sp_confirmar_picking
    @id_picking          INT,
    @nro_lote_escaneado  VARCHAR(30),
    @cantidad_escaneada  INT,
    @condicion_ok        BIT = 1,
    @fecha_hora          DATETIME2(0) = NULL,
    @resultado           VARCHAR(10) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @fecha_hora = ISNULL(@fecha_hora, SYSDATETIME());
    DECLARE @tc INT = @@TRANCOUNT;
    DECLARE @mensaje VARCHAR(200);

    BEGIN TRY
        IF @tc = 0 BEGIN TRANSACTION; ELSE SAVE TRANSACTION sp_confirmar_picking;

        DECLARE @estado VARCHAR(10), @id_lote INT, @cantidad INT, @id_pedido INT,
                @id_producto INT, @fecha_asignacion DATETIME2(0);

        SELECT @estado = estado, @id_lote = id_lote, @cantidad = cantidad, @id_pedido = id_pedido,
               @id_producto = id_producto, @fecha_asignacion = fecha_hora_asignacion
        FROM dbo.Picking WITH (UPDLOCK, ROWLOCK)
        WHERE id_picking = @id_picking;

        IF @estado IS NULL
            THROW 50030, 'El picking indicado no existe.', 1;
        IF @estado <> 'ASIGNADO'
            THROW 50031, 'El picking ya fue resuelto: una confirmación no puede repetirse (RN8).', 1;
        IF @fecha_hora < @fecha_asignacion
            THROW 50032, 'La fecha de confirmación es anterior a la asignación.', 1;

        DECLARE @nro_lote VARCHAR(30), @estado_lote VARCHAR(10), @vencimiento DATE, @stock INT;
        SELECT @nro_lote = nro_lote, @estado_lote = estado, @vencimiento = fecha_vencimiento, @stock = stock_actual
        FROM dbo.Lote WITH (UPDLOCK, ROWLOCK)
        WHERE id_lote = @id_lote;

        DECLARE @motivo VARCHAR(10) =
            CASE
                WHEN ISNULL(@nro_lote_escaneado, '') <> @nro_lote      THEN 'LOTE'
                WHEN ISNULL(@cantidad_escaneada, -1) <> @cantidad      THEN 'CANTIDAD'
                WHEN ISNULL(@condicion_ok, 0) = 0                      THEN 'CONDICION'
                WHEN @estado_lote <> 'HABILITADO'                      THEN 'CONDICION'
                WHEN @vencimiento <= CAST(@fecha_hora AS DATE)         THEN 'CONDICION'
            END;

        IF @motivo IS NOT NULL
        BEGIN
            -- Intento rechazado: queda registrado y no descuenta stock (RN6)
            UPDATE dbo.Picking
            SET estado = 'BLOQUEADO', motivo_bloqueo = @motivo, fecha_hora_resolucion = @fecha_hora
            WHERE id_picking = @id_picking;

            SET @resultado = 'BLOQUEADO';
            SET @mensaje = 'Picking ' + CAST(@id_picking AS VARCHAR(10)) + ' BLOQUEADO por ' + @motivo +
                CASE WHEN @estado_lote <> 'HABILITADO' THEN ' (lote bloqueado)'
                     WHEN @vencimiento <= CAST(@fecha_hora AS DATE) THEN ' (lote vencido)'
                     ELSE '' END + '. Registre un nuevo picking para corregir.';
        END
        ELSE
        BEGIN
            -- RN7: lo confirmado de la línea no puede superar lo solicitado
            IF (SELECT ISNULL(SUM(cantidad), 0) FROM dbo.Picking
                WHERE id_pedido = @id_pedido AND id_producto = @id_producto AND estado = 'CONFIRMADO')
               + @cantidad > (SELECT cantidad FROM dbo.DetallePedido WHERE id_pedido = @id_pedido AND id_producto = @id_producto)
                THROW 50033, 'La cantidad confirmada superaría la cantidad solicitada (RN7).', 1;

            -- RN7 / RN8: no se puede descontar más que el stock del lote
            IF @stock < @cantidad
                THROW 50034, 'Stock insuficiente en el lote para confirmar el picking.', 1;

            UPDATE dbo.Lote SET stock_actual = stock_actual - @cantidad WHERE id_lote = @id_lote;

            UPDATE dbo.Picking
            SET estado = 'CONFIRMADO', fecha_hora_resolucion = @fecha_hora
            WHERE id_picking = @id_picking;

            SET @resultado = 'CONFIRMADO';
            SET @mensaje = 'Picking ' + CAST(@id_picking AS VARCHAR(10)) + ' CONFIRMADO: se descontaron ' +
                           CAST(@cantidad AS VARCHAR(10)) + ' unidades del lote ' + @nro_lote + '.';
        END;

        IF @tc = 0 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @tc = 0 AND XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        ELSE IF @tc > 0 AND XACT_STATE() = 1 ROLLBACK TRANSACTION sp_confirmar_picking;
        THROW;
    END CATCH;

    PRINT @mensaje;
END;
GO

/* ---------------------------------------------------------------------
   EMPAQUE
   --------------------------------------------------------------------- */

-- RF6: crea una caja (bulto) para un destino, con sus identificadores únicos.
CREATE OR ALTER PROCEDURE dbo.sp_crear_caja
    @id_destino     INT,
    @codigo_qr      VARCHAR(64),
    @codigo_barras  VARCHAR(30),
    @fecha_hora     DATETIME2(0) = NULL,
    @id_caja        INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Destino WHERE id_destino = @id_destino)
        THROW 50040, 'El destino indicado no existe.', 1;

    INSERT INTO dbo.Caja (codigo_qr, codigo_barras, id_destino, fecha_hora_armado)
    VALUES (@codigo_qr, @codigo_barras, @id_destino, ISNULL(@fecha_hora, SYSDATETIME()));

    SET @id_caja = SCOPE_IDENTITY();
END;
GO

-- RF6 / RN9 / RN10 / RN11: empaca en una caja una cantidad de un picking
-- confirmado. Si el picking ya tenía unidades en esa caja, se acumulan.
-- Las reglas (solo confirmados, cantidad acumulada, mismo destino y
-- conservación compatible) las controla el trigger de ContenidoCaja, de modo
-- que se cumplen por cualquier vía de carga.
CREATE OR ALTER PROCEDURE dbo.sp_empacar
    @id_caja    INT,
    @id_picking INT,
    @cantidad   INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @tc INT = @@TRANCOUNT;

    IF @cantidad IS NULL OR @cantidad <= 0
        THROW 50041, 'La cantidad a empacar debe ser positiva.', 1;

    BEGIN TRY
        IF @tc = 0 BEGIN TRANSACTION; ELSE SAVE TRANSACTION sp_empacar;

        IF EXISTS (SELECT 1 FROM dbo.ContenidoCaja WITH (UPDLOCK) WHERE id_caja = @id_caja AND id_picking = @id_picking)
            UPDATE dbo.ContenidoCaja SET cantidad = cantidad + @cantidad
            WHERE id_caja = @id_caja AND id_picking = @id_picking;
        ELSE
            INSERT INTO dbo.ContenidoCaja (id_caja, id_picking, cantidad)
            VALUES (@id_caja, @id_picking, @cantidad);

        IF @tc = 0 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @tc = 0 AND XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        ELSE IF @tc > 0 AND XACT_STATE() = 1 ROLLBACK TRANSACTION sp_empacar;
        THROW;
    END CATCH;
END;
GO

/* ---------------------------------------------------------------------
   TRANSPORTE Y RECEPCIÓN
   --------------------------------------------------------------------- */

-- RF7: planifica una ruta (salida concreta de un vehículo con un conductor).
-- La unicidad por vehículo/fecha y conductor/fecha la garantiza el motor (RN16).
CREATE OR ALTER PROCEDURE dbo.sp_planificar_ruta
    @fecha          DATE,
    @id_vehiculo    INT,
    @id_conductor   INT,
    @id_ruta        INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO dbo.Ruta (fecha, id_vehiculo, id_conductor, estado)
    VALUES (@fecha, @id_vehiculo, @id_conductor, 'PLANIFICADA');

    SET @id_ruta = SCOPE_IDENTITY();
END;
GO

-- RF7: agrega una parada (entrega) al final de una ruta planificada.
CREATE OR ALTER PROCEDURE dbo.sp_agregar_parada
    @id_ruta    INT,
    @id_destino INT,
    @id_entrega INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Ruta WHERE id_ruta = @id_ruta AND estado = 'PLANIFICADA')
        THROW 50050, 'Solo pueden agregarse paradas a una ruta planificada.', 1;

    INSERT INTO dbo.Entrega (id_ruta, id_destino, orden_parada)
    SELECT @id_ruta, @id_destino, ISNULL(MAX(orden_parada), 0) + 1
    FROM dbo.Entrega
    WHERE id_ruta = @id_ruta;

    SET @id_entrega = SCOPE_IDENTITY();
END;
GO

-- RF8 / RN13 / RN14: carga una caja en una parada. Las validaciones de
-- destino, cadena de frío y contenido las aplica el trigger de CargaDespacho.
CREATE OR ALTER PROCEDURE dbo.sp_cargar_caja
    @id_caja    INT,
    @id_entrega INT,
    @fecha_hora DATETIME2(0) = NULL,
    @id_carga   INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (SELECT 1 FROM dbo.CargaDespacho WHERE id_caja = @id_caja AND resultado IN ('PENDIENTE','RECIBIDA'))
        THROW 50051, 'La caja ya tiene una carga activa (pendiente o recibida) (RN14).', 1;

    INSERT INTO dbo.CargaDespacho (id_caja, id_entrega, fecha_hora_carga, resultado)
    VALUES (@id_caja, @id_entrega, ISNULL(@fecha_hora, SYSDATETIME()), 'PENDIENTE');

    SET @id_carga = SCOPE_IDENTITY();
END;
GO

-- RN11 del enunciado (despacho): registra la salida de la ruta y devuelve el
-- detalle de lo transportado (vehículo, conductor, paradas y cajas).
CREATE OR ALTER PROCEDURE dbo.sp_iniciar_ruta
    @id_ruta    INT,
    @hora_salida DATETIME2(0) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Ruta WHERE id_ruta = @id_ruta AND estado = 'PLANIFICADA')
        THROW 50052, 'La ruta no existe o no está planificada.', 1;

    IF NOT EXISTS (SELECT 1 FROM dbo.Entrega e JOIN dbo.CargaDespacho cd ON cd.id_entrega = e.id_entrega
                   WHERE e.id_ruta = @id_ruta AND cd.resultado = 'PENDIENTE')
        THROW 50053, 'La ruta no tiene cajas cargadas.', 1;

    UPDATE dbo.Ruta
    SET estado = 'EN_CURSO', hora_salida = ISNULL(@hora_salida, SYSDATETIME())
    WHERE id_ruta = @id_ruta;

    SELECT r.id_ruta, r.fecha, r.hora_salida, v.patente, v.refrigerado,
           co.apellido + ', ' + co.nombre AS conductor,
           e.orden_parada, d.nombre AS destino, c.codigo_qr, ec.unidades, ec.requiere_frio
    FROM dbo.Ruta r
    JOIN dbo.Vehiculo v        ON v.id_vehiculo = r.id_vehiculo
    JOIN dbo.Conductor co      ON co.id_conductor = r.id_conductor
    JOIN dbo.Entrega e         ON e.id_ruta = r.id_ruta
    JOIN dbo.Destino d         ON d.id_destino = e.id_destino
    JOIN dbo.CargaDespacho cd  ON cd.id_entrega = e.id_entrega AND cd.resultado = 'PENDIENTE'
    JOIN dbo.Caja c            ON c.id_caja = cd.id_caja
    JOIN dbo.vw_EstadoCaja ec  ON ec.id_caja = c.id_caja
    WHERE r.id_ruta = @id_ruta
    ORDER BY e.orden_parada, c.id_caja;
END;
GO

-- RF8 / RN15: registra la recepción de una caja en destino. Para cajas con
-- cadena de frío exige la temperatura. Un rechazo genera una incidencia y la
-- caja queda disponible para una nueva carga (reprogramación).
CREATE OR ALTER PROCEDURE dbo.sp_registrar_recepcion
    @id_carga       INT,
    @resultado      VARCHAR(10),
    @fecha_hora     DATETIME2(0) = NULL,
    @temperatura    DECIMAL(4,1) = NULL,
    @motivo_rechazo VARCHAR(250) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @fecha_hora = ISNULL(@fecha_hora, SYSDATETIME());
    DECLARE @tc INT = @@TRANCOUNT;
    DECLARE @id_caja INT, @id_entrega INT;

    SELECT @id_caja = id_caja, @id_entrega = id_entrega
    FROM dbo.CargaDespacho
    WHERE id_carga = @id_carga AND resultado = 'PENDIENTE';

    IF @id_caja IS NULL
        THROW 50060, 'La carga no existe o ya tiene un resultado registrado.', 1;

    IF @resultado NOT IN ('RECIBIDA','RECHAZADA')
        THROW 50061, 'El resultado debe ser RECIBIDA o RECHAZADA.', 1;

    IF @resultado = 'RECIBIDA' AND @temperatura IS NULL AND dbo.fn_caja_requiere_frio(@id_caja) = 1
        THROW 50062, 'La caja contiene productos de cadena de frío: debe registrarse la temperatura de recepción.', 1;

    IF @resultado = 'RECHAZADA' AND @motivo_rechazo IS NULL
        THROW 50063, 'Debe indicarse el motivo del rechazo.', 1;

    BEGIN TRY
        IF @tc = 0 BEGIN TRANSACTION; ELSE SAVE TRANSACTION sp_registrar_recepcion;

        UPDATE dbo.CargaDespacho
        SET resultado = @resultado, fecha_hora_recepcion = @fecha_hora, temperatura_recepcion = @temperatura
        WHERE id_carga = @id_carga;

        UPDATE dbo.Entrega
        SET fecha_hora_llegada = @fecha_hora
        WHERE id_entrega = @id_entrega AND fecha_hora_llegada IS NULL;

        IF @resultado = 'RECHAZADA'
            INSERT INTO dbo.Incidencia (etapa, fecha_hora, descripcion, id_carga)
            VALUES ('TRANSPORTE', @fecha_hora, LEFT('Caja rechazada en destino: ' + @motivo_rechazo, 300), @id_carga);

        IF @tc = 0 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @tc = 0 AND XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        ELSE IF @tc > 0 AND XACT_STATE() = 1 ROLLBACK TRANSACTION sp_registrar_recepcion;
        THROW;
    END CATCH;
END;
GO

-- Cierra una ruta en curso registrando la hora de regreso.
CREATE OR ALTER PROCEDURE dbo.sp_finalizar_ruta
    @id_ruta      INT,
    @hora_regreso DATETIME2(0) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Ruta WHERE id_ruta = @id_ruta AND estado = 'EN_CURSO')
        THROW 50054, 'La ruta no está en curso.', 1;

    UPDATE dbo.Ruta
    SET estado = 'FINALIZADA', hora_regreso = ISNULL(@hora_regreso, SYSDATETIME())
    WHERE id_ruta = @id_ruta;
END;
GO

/* ---------------------------------------------------------------------
   INCIDENCIAS
   --------------------------------------------------------------------- */

-- RF9 / RN17: registra una incidencia vinculada a la operación que la originó.
-- La exclusividad y la coherencia con la etapa las garantiza el CHECK del arco.
CREATE OR ALTER PROCEDURE dbo.sp_registrar_incidencia
    @etapa       VARCHAR(12),
    @descripcion VARCHAR(300),
    @id_pedido   INT = NULL,
    @id_picking  INT = NULL,
    @id_carga    INT = NULL,
    @fecha_hora  DATETIME2(0) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO dbo.Incidencia (etapa, fecha_hora, descripcion, id_pedido, id_picking, id_carga)
    VALUES (@etapa, ISNULL(@fecha_hora, SYSDATETIME()), @descripcion, @id_pedido, @id_picking, @id_carga);
END;
GO

PRINT 'Script 03: procedimientos almacenados creados.';
GO

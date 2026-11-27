/* =====================================================================
   TP Ingeniería de Datos I - ANDREANI
   Etapa 2 - Script 02: funciones definidas por el usuario y vistas.
   ===================================================================== */

USE AndreaniLogistica;
GO
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO

/* ---------------------------------------------------------------------
   FUNCIONES ESCALARES
   --------------------------------------------------------------------- */

-- Stock que puede asignarse a nuevos pickings: saldo del lote menos las
-- cantidades ya asignadas que todavía no se confirmaron. Evita asignar dos
-- veces las mismas unidades (usada por la asignación FEFO).
CREATE OR ALTER FUNCTION dbo.fn_stock_disponible (@id_lote INT)
RETURNS INT
AS
BEGIN
    DECLARE @disponible INT;

    SELECT @disponible = l.stock_actual - ISNULL((
               SELECT SUM(p.cantidad)
               FROM dbo.Picking p
               WHERE p.id_lote = l.id_lote
                 AND p.estado = 'ASIGNADO'), 0)
    FROM dbo.Lote l
    WHERE l.id_lote = @id_lote;

    RETURN @disponible;
END;
GO

-- Indica si una zona de almacenamiento es compatible con un producto: el
-- rango de temperatura de la zona debe quedar dentro del rango admitido por
-- el producto (RN3). Usada al registrar el ingreso de un lote.
CREATE OR ALTER FUNCTION dbo.fn_zona_compatible (@id_producto INT, @id_zona INT)
RETURNS BIT
AS
BEGIN
    DECLARE @ok BIT = 0;

    IF EXISTS (
        SELECT 1
        FROM dbo.Producto p
        CROSS JOIN dbo.ZonaAlmacenamiento z
        WHERE p.id_producto = @id_producto
          AND z.id_zona = @id_zona
          AND z.temp_min >= p.temp_min
          AND z.temp_max <= p.temp_max)
        SET @ok = 1;

    RETURN @ok;
END;
GO

-- Indica si una caja contiene algún producto de cadena de frío. El dato no se
-- almacena en Caja porque se deriva de su contenido (evita redundancia).
CREATE OR ALTER FUNCTION dbo.fn_caja_requiere_frio (@id_caja INT)
RETURNS BIT
AS
BEGIN
    DECLARE @frio BIT = 0;

    IF EXISTS (
        SELECT 1
        FROM dbo.ContenidoCaja cc
        JOIN dbo.Picking pk  ON pk.id_picking = cc.id_picking
        JOIN dbo.Producto pr ON pr.id_producto = pk.id_producto
        WHERE cc.id_caja = @id_caja
          AND pr.cadena_frio = 1)
        SET @frio = 1;

    RETURN @frio;
END;
GO

/* ---------------------------------------------------------------------
   VISTAS
   --------------------------------------------------------------------- */

-- Stock por lote con su producto, empresa titular, zona y disponibilidad.
-- Responde P5 y es la base del KPI K2 (stock próximo a vencer).
CREATE OR ALTER VIEW dbo.vw_StockLote
AS
SELECT
    l.id_lote,
    pr.codigo                    AS codigo_producto,
    pr.nombre                    AS producto,
    e.razon_social               AS empresa_titular,
    l.nro_lote,
    l.fecha_vencimiento,
    l.estado                     AS estado_lote,
    z.nombre                     AS zona,
    pr.cadena_frio,
    l.cantidad_ingreso,
    l.stock_actual,
    ISNULL(asg.cantidad_asignada, 0)                  AS cantidad_asignada,
    l.stock_actual - ISNULL(asg.cantidad_asignada, 0) AS stock_disponible
FROM dbo.Lote l
JOIN dbo.Producto pr           ON pr.id_producto = l.id_producto
JOIN dbo.EmpresaCliente e      ON e.id_empresa = pr.id_empresa
JOIN dbo.ZonaAlmacenamiento z  ON z.id_zona = l.id_zona
OUTER APPLY (
    SELECT SUM(p.cantidad) AS cantidad_asignada
    FROM dbo.Picking p
    WHERE p.id_lote = l.id_lote AND p.estado = 'ASIGNADO'
) asg;
GO

-- Avance de cada línea de pedido: cantidad solicitada, confirmada en picking,
-- empacada y efectivamente recibida, con la fecha de la última recepción.
-- Base del KPI K1 (pedidos entregados a tiempo).
CREATE OR ALTER VIEW dbo.vw_AvanceLineaPedido
AS
SELECT
    d.id_pedido,
    d.id_producto,
    d.cantidad                       AS cantidad_solicitada,
    ISNULL(cf.cantidad_confirmada, 0) AS cantidad_confirmada,
    ISNULL(em.cantidad_empacada, 0)   AS cantidad_empacada,
    ISNULL(rc.cantidad_recibida, 0)   AS cantidad_recibida,
    rc.fecha_ultima_recepcion
FROM dbo.DetallePedido d
OUTER APPLY (
    SELECT SUM(p.cantidad) AS cantidad_confirmada
    FROM dbo.Picking p
    WHERE p.id_pedido = d.id_pedido AND p.id_producto = d.id_producto
      AND p.estado = 'CONFIRMADO'
) cf
OUTER APPLY (
    SELECT SUM(cc.cantidad) AS cantidad_empacada
    FROM dbo.Picking p
    JOIN dbo.ContenidoCaja cc ON cc.id_picking = p.id_picking
    WHERE p.id_pedido = d.id_pedido AND p.id_producto = d.id_producto
) em
OUTER APPLY (
    -- Una caja tiene a lo sumo una carga RECIBIDA, por lo que no hay doble conteo
    SELECT SUM(cc.cantidad)              AS cantidad_recibida,
           MAX(cd.fecha_hora_recepcion)  AS fecha_ultima_recepcion
    FROM dbo.Picking p
    JOIN dbo.ContenidoCaja cc ON cc.id_picking = p.id_picking
    JOIN dbo.CargaDespacho cd ON cd.id_caja = cc.id_caja AND cd.resultado = 'RECIBIDA'
    WHERE p.id_pedido = d.id_pedido AND p.id_producto = d.id_producto
) rc;
GO

-- Estado actual de cada caja según su última carga: SIN_CARGAR, PENDIENTE,
-- RECIBIDA o RECHAZADA (rechazada y todavía no reprogramada). Responde P6.
CREATE OR ALTER VIEW dbo.vw_EstadoCaja
AS
SELECT
    c.id_caja,
    c.codigo_qr,
    c.codigo_barras,
    d.nombre                         AS destino,
    d.zona,
    c.fecha_hora_armado,
    dbo.fn_caja_requiere_frio(c.id_caja) AS requiere_frio,
    ISNULL(u.unidades, 0)            AS unidades,
    ISNULL(uc.resultado, 'SIN_CARGAR') AS estado_actual,
    uc.id_carga                      AS id_ultima_carga,
    uc.id_ruta,
    uc.fecha_ruta,
    uc.fecha_hora_recepcion,
    uc.temperatura_recepcion,
    ISNULL(nc.cantidad_cargas, 0)    AS cantidad_cargas
FROM dbo.Caja c
JOIN dbo.Destino d ON d.id_destino = c.id_destino
OUTER APPLY (
    SELECT SUM(cc.cantidad) AS unidades
    FROM dbo.ContenidoCaja cc WHERE cc.id_caja = c.id_caja
) u
OUTER APPLY (
    SELECT TOP (1) cd.id_carga, cd.resultado, cd.fecha_hora_recepcion,
           cd.temperatura_recepcion, r.id_ruta, r.fecha AS fecha_ruta
    FROM dbo.CargaDespacho cd
    JOIN dbo.Entrega e ON e.id_entrega = cd.id_entrega
    JOIN dbo.Ruta r    ON r.id_ruta = e.id_ruta
    WHERE cd.id_caja = c.id_caja
    ORDER BY cd.fecha_hora_carga DESC, cd.id_carga DESC
) uc
OUTER APPLY (
    SELECT COUNT(*) AS cantidad_cargas
    FROM dbo.CargaDespacho cd WHERE cd.id_caja = c.id_caja
) nc;
GO

-- Recorrido completo de la mercadería por lote: lote -> picking confirmado ->
-- contenido de caja -> caja -> cargas (rutas y paradas) -> destino y resultado.
-- Incluye los pickings aún no empacados y las cajas aún no cargadas.
CREATE OR ALTER VIEW dbo.vw_Trazabilidad
AS
SELECT
    l.id_lote,
    pr.codigo              AS codigo_producto,
    pr.nombre              AS producto,
    l.nro_lote,
    l.fecha_vencimiento,
    l.estado               AS estado_lote,
    pe.id_pedido,
    pe.nro_orden,
    em.razon_social        AS empresa_cliente,
    pk.id_picking,
    pk.cantidad            AS cantidad_confirmada,
    pk.fecha_hora_resolucion AS fecha_hora_picking,
    cc.cantidad            AS cantidad_en_caja,
    c.id_caja,
    c.codigo_qr,
    cd.id_carga,
    r.id_ruta,
    r.fecha                AS fecha_ruta,
    v.patente,
    de.nombre              AS destino,
    de.localidad,
    ISNULL(cd.resultado, CASE WHEN c.id_caja IS NULL THEN 'SIN_EMPACAR' ELSE 'SIN_CARGAR' END) AS resultado,
    cd.fecha_hora_recepcion,
    cd.temperatura_recepcion
FROM dbo.Lote l
JOIN dbo.Producto pr       ON pr.id_producto = l.id_producto
JOIN dbo.Picking pk        ON pk.id_lote = l.id_lote AND pk.estado = 'CONFIRMADO'
JOIN dbo.Pedido pe         ON pe.id_pedido = pk.id_pedido
JOIN dbo.EmpresaCliente em ON em.id_empresa = pe.id_empresa
JOIN dbo.Destino de        ON de.id_destino = pe.id_destino
LEFT JOIN dbo.ContenidoCaja cc ON cc.id_picking = pk.id_picking
LEFT JOIN dbo.Caja c           ON c.id_caja = cc.id_caja
LEFT JOIN dbo.CargaDespacho cd ON cd.id_caja = c.id_caja
LEFT JOIN dbo.Entrega en       ON en.id_entrega = cd.id_entrega
LEFT JOIN dbo.Ruta r           ON r.id_ruta = en.id_ruta
LEFT JOIN dbo.Vehiculo v       ON v.id_vehiculo = r.id_vehiculo;
GO

/* ---------------------------------------------------------------------
   FUNCIONES CON VALOR DE TABLA
   --------------------------------------------------------------------- */

-- Trazabilidad de un lote puntual (retiro de lote / auditoría ANMAT).
CREATE OR ALTER FUNCTION dbo.fn_trazabilidad_lote (@id_lote INT)
RETURNS TABLE
AS
RETURN
    SELECT *
    FROM dbo.vw_Trazabilidad
    WHERE id_lote = @id_lote;
GO

-- Cumplimiento de cada pedido cuya fecha comprometida venció a la fecha de
-- corte: A_TIEMPO (recibido completo en o antes de la fecha comprometida),
-- TARDE (recibido completo después) o INCUMPLIDO (no recibido completo).
-- Solo cuentan las recepciones registradas hasta la fecha de corte.
CREATE OR ALTER FUNCTION dbo.fn_cumplimiento_pedidos (@fecha_corte DATE)
RETURNS TABLE
AS
RETURN
    SELECT
        p.id_pedido,
        p.nro_orden,
        p.id_empresa,
        p.id_destino,
        p.fecha_comprometida,
        x.cantidad_solicitada,
        x.cantidad_recibida,
        x.fecha_entrega_completa,
        CASE
            WHEN x.lineas_incompletas > 0                               THEN 'INCUMPLIDO'
            WHEN x.fecha_entrega_completa <= p.fecha_comprometida       THEN 'A_TIEMPO'
            ELSE 'TARDE'
        END AS cumplimiento
    FROM dbo.Pedido p
    CROSS APPLY (
        SELECT
            SUM(d.cantidad)                    AS cantidad_solicitada,
            SUM(ISNULL(r.recibida, 0))         AS cantidad_recibida,
            SUM(CASE WHEN ISNULL(r.recibida, 0) < d.cantidad THEN 1 ELSE 0 END) AS lineas_incompletas,
            CAST(MAX(r.ultima) AS DATE)        AS fecha_entrega_completa
        FROM dbo.DetallePedido d
        OUTER APPLY (
            SELECT SUM(cc.cantidad) AS recibida, MAX(cd.fecha_hora_recepcion) AS ultima
            FROM dbo.Picking pk
            JOIN dbo.ContenidoCaja cc ON cc.id_picking = pk.id_picking
            JOIN dbo.CargaDespacho cd ON cd.id_caja = cc.id_caja
                                     AND cd.resultado = 'RECIBIDA'
                                     AND CAST(cd.fecha_hora_recepcion AS DATE) <= @fecha_corte
            WHERE pk.id_pedido = d.id_pedido AND pk.id_producto = d.id_producto
        ) r
        WHERE d.id_pedido = p.id_pedido
    ) x
    WHERE p.fecha_comprometida <= @fecha_corte
      AND p.estado <> 'RECHAZADO';
GO

PRINT 'Script 02: funciones y vistas creadas.';
GO

window.DandelionMap = {
  mapOptions: {
    mapTypeControl: false,
    scaleControl: true,
    streetViewControl: false,
    fullscreenControl: false,
    maxZoom: 16,
    minZoom: 1,
    gestureHandling: 'greedy',
    clickableIcons: false,
    disableDoubleClickZoom: false
  },

  // A local group's area, drawn as a quiet line around it, over the hexagons of people (drawCells) so both still read.
  // Google Maps needs a plain colour, so resolve --bs-black when a polygon is drawn: black stands out from the hexagons
  // and the map
  get polygonStyle () {
    const color = cssColor('var(--bs-black)')
    return {
      strokeColor: color,
      strokeOpacity: 0.9,
      strokeWeight: 2.5,
      fillOpacity: 0,
      clickable: false,
      zIndex: 10
    }
  },

  // A person's area: the hexagon they're in (MapHexagons), which the server sends as a point's corners. They're shown at
  // its centre, so the map draws the hexagon in their colour, under the quiet line of a local group's area
  areaStyle: function (color) {
    return {
      strokeColor: color,
      strokeOpacity: 0.8,
      strokeWeight: 1,
      fillColor: color,
      fillOpacity: 0.2,
      zIndex: 5
    };
  },

  // Model configurations for map markers: app.css draws a .map-marker pin in the colour, with the icon on it, or for a
  // point with an area (a person), a round .map-person badge, so nothing points at one spot where they might be
  models: [
    { name: 'Account', color: 'var(--color-green-500)', icon: 'bi bi-person-fill' },
    { name: 'ActivityApplication', color: 'var(--color-green-500)', icon: 'bi bi-person-fill' },
    { name: 'Event', color: 'var(--color-red-400)', icon: 'bi bi-calendar-event' },
    { name: 'Gathering', color: 'var(--color-green-500)', icon: 'bi bi-people-fill' },
    { name: 'Organisation', color: 'var(--color-red-400)', icon: 'bi bi-flag-fill' },
    { name: 'Organisationship', color: 'var(--color-green-500)', icon: 'bi bi-person-fill' },
    { name: 'PrivateSession', color: 'var(--color-green-500)', icon: 'bi bi-person-hearts' }
  ],

  dynamicLoadingTimeout: 500,

  // Helper functions for bounds validation and fallback
  validateBounds: function (bounds) {
    if (!bounds) return null;

    var west = parseFloat(bounds.west || bounds[0]);
    var south = parseFloat(bounds.south || bounds[1]);
    var east = parseFloat(bounds.east || bounds[2]);
    var north = parseFloat(bounds.north || bounds[3]);

    if (!isNaN(west) && !isNaN(south) && !isNaN(east) && !isNaN(north)) {
      return { west: west, south: south, east: east, north: north };
    }

    return null;
  },

  setDefaultView: function () {
    window.map.setCenter({ lat: 0, lng: 35 });
    window.map.setZoom(0);
  },

  fitValidBounds: function (bounds) {
    var validBounds = this.validateBounds(bounds);
    if (validBounds) {
      window.map.fitBounds(validBounds);
      return true;
    } else {
      this.setDefaultView();
      return false;
    }
  },

  fillScreen: function () {
    // In an embed, the iframe grows to fit its content, so filling it would feed back on itself: size to the screen instead
    if (window.self !== window.top) {
      document.getElementById('map-canvas').style.height = Math.round(window.screen.availHeight * 0.7) + 'px';
      return;
    }

    const mapContainer = document.getElementById('map-container');
    const mapContainerTop = mapContainer.getBoundingClientRect().top;
    const headerHeight = mapContainerTop;
    const remainingHeight = window.innerHeight - headerHeight;
    const minHeight = window.innerHeight * 0.5;
    const finalHeight = Math.max(remainingHeight, minHeight);
    document.getElementById('map-canvas').style.height = finalHeight + 'px';
  },

  // Initialize map with given configuration. The Maps libraries load on demand (see layouts/_dependencies.erb)
  initializeMap: async function (config) {
    try {
      await Promise.all([google.maps.importLibrary('maps'), google.maps.importLibrary('marker')]);
    } catch (error) {
      console.error('Error loading Google Maps:', error);
      $('#map-container').html('<div class="alert alert-warning"><p class="mb-0">Please enable cookies and refresh the page to view the map</p></div>');
      return;
    }

    window.mapTimer = null;

    if (config.fillScreen) {
      var self = this;
      self.fillScreen();
      $(window).on('resize', function () { self.fillScreen(); });
    }

    // Advanced markers need a map ID
    window.map = new google.maps.Map(document.getElementById('map-canvas'), Object.assign({ mapId: config.mapId }, this.mapOptions));
    var bounds = new google.maps.LatLngBounds();

    var infowindow = new google.maps.InfoWindow();
    window.mapInfoWindow = infowindow;
    window.mapAreas = [];

    var markers = this.createMarkers(config.points, infowindow, bounds);

    var polygons = this.createPolygons(config.polygonPaths, bounds);

    this.setupClustering(markers, infowindow);

    this.setMapBounds(bounds, config);

    if (config.url) {
      this.setupDynamicLoading(config);
    }

    if (config.fillScreen) {
      this.fillScreen();
    }

    return { map: window.map, markers: markers, polygons: polygons };
  },

  createMarkers: function (points, infowindow, bounds) {
    var markers = [];
    // The people in each hexagon drawn, by its corners
    var areas = {};

    for (var i = 0; i < points.length; i++) {
      const point = points[i];
      var modelConfig = this.models.find(model => model.name === point.model_name);

      var pin = document.createElement('div');
      pin.className = point.corners ? 'map-person' : 'map-marker';
      pin.style.setProperty('--map-marker-color', modelConfig.color);
      pin.innerHTML = '<i class="' + modelConfig.icon + '"></i>';

      var marker = new google.maps.marker.AdvancedMarkerElement({
        position: { lat: point.lat, lng: point.lng },
        content: pin,
        gmpClickable: true
      });
      marker.modelName = point.model_name;
      marker.pointId = point.id;
      marker.n = point.n;

      this.addMarkerClickListener(marker, infowindow);

      bounds.extend(marker.position);

      if (point.corners) {
        var key = JSON.stringify(point.corners);
        areas[key] = areas[key] || this.createArea(point, modelConfig.color, infowindow, bounds);
        areas[key].markers.push(marker);
      }

      markers.push(marker);
    }

    return markers;
  },

  // A person's hexagon, which opens everyone in it when clicked, as a cluster of them does
  createArea: function (point, color, infowindow, bounds) {
    var self = this;
    var path = point.corners.map(function (corner) { return { lat: corner[0], lng: corner[1] }; });
    var polygon = new google.maps.Polygon(Object.assign({ map: window.map, paths: path }, this.areaStyle(cssColor(color))));
    var area = { polygon: polygon, markers: [] };
    polygon.addListener('click', function () {
      self.openPoints(area.markers, { lat: point.lat, lng: point.lng }, infowindow, null);
    });
    path.forEach(function (corner) { bounds.extend(corner); });
    window.mapAreas.push(polygon);
    return area;
  },

  clearAreas: function () {
    (window.mapAreas || []).forEach(function (polygon) { polygon.setMap(null); });
    window.mapAreas = [];
  },

  addMarkerClickListener: function (marker, infowindow) {
    var self = this;
    marker.addEventListener('gmp-click', function () {
      var timeout = self.dynamicLoadingTimeout;
      setTimeout(function () {
        clearTimeout(window.mapTimer);
      }, timeout);

      // Fade the marker while its details load
      marker.classList.add('map-loading');

      infowindow.close();

      $.get('/points/' + marker.modelName + '/' + marker.pointId)
        .done(function (data) {
          infowindow.setContent('<div class="infowindow">' + data + '</div>');
          infowindow.open({ map: window.map, anchor: marker });
        })
        .fail(function (xhr, status, error) {
          console.error('Error loading marker data:', error);
        })
        .always(function () {
          marker.classList.remove('map-loading');
        });
    });
  },

  createPolygons: function (polygonPaths, bounds) {
    var polygons = [];

    for (var i = 0; i < polygonPaths.length; i++) {
      var polygon = new google.maps.Polygon(Object.assign({}, this.polygonStyle, {
        map: window.map,
        paths: polygonPaths[i]
      }));

      var paths = polygon.getPaths();
      for (var ii = 0; ii < paths.getLength(); ii++) {
        var path = paths.getAt(ii);
        for (var iii = 0; iii < path.getLength(); iii++) {
          bounds.extend(path.getAt(iii));
        }
      }

      polygons.push(polygon);
    }

    return polygons;
  },

  // A cluster is a .map-cluster circle (app.css) that turns from green to orange to red as it grows
  renderCluster: function (cluster) {
    var count = cluster.count;
    var circle = document.createElement('div');
    circle.className = 'map-cluster ' + (count < 10 ? 'map-cluster-sm' : count < 100 ? 'map-cluster-md' : 'map-cluster-lg');
    circle.textContent = count;

    return new google.maps.marker.AdvancedMarkerElement({
      position: cluster.position,
      content: circle,
      gmpClickable: true,
      zIndex: 1000 + count
    });
  },

  setupClustering: function (markers, infowindow) {
    var self = this;
    window.markerClusterer = new markerClusterer.MarkerClusterer({
      map: window.map,
      markers: markers,
      renderer: { render: function (cluster) { return self.renderCluster(cluster); } },
      // At the closest zoom, the points in a cluster share a place, so list them all rather than zooming
      onClusterClick: function (event, cluster) {
        if (window.map.getZoom() >= self.mapOptions.maxZoom) {
          self.handleClusterClick(cluster, infowindow);
        } else {
          window.map.setCenter(cluster.position);
          window.map.setZoom(window.map.getZoom() + 2);
        }
      }
    });
  },

  handleClusterClick: function (cluster, infowindow) {
    this.openPoints(cluster.markers, cluster.position, infowindow, cluster.marker);
  },

  // Open the details of markers together at position, fading fadedMarker (a cluster's, if any) while they load
  openPoints: function (markers, position, infowindow, fadedMarker) {
    markers = markers.slice();
    markers.sort(function (a, b) {
      return a.n - b.n;
    });

    infowindow.close();
    infowindow.setPosition(position);

    setTimeout(function () {
      clearTimeout(window.mapTimer);
    }, this.dynamicLoadingTimeout);

    // Fade the cluster while its details load
    var clusterMarker = fadedMarker;
    if (clusterMarker) {
      clusterMarker.classList.add('map-loading');
    }

    // Show those that load, in order, once every request has settled: one that fails (a profile the viewer may not
    // open) leaves the others to show, where $.when would give up on them all
    var contents = [];
    var pending = markers.length;
    var finish = function () {
      var content = contents.filter(Boolean).join('');
      infowindow.setContent('<div class="infowindow">' + (content.length > 0 ? content : '<em>Nothing to show</em>') + '</div>');
      infowindow.open({ map: window.map });
      if (clusterMarker) {
        clusterMarker.classList.remove('map-loading');
      }
    };
    if (pending === 0) {
      finish();
      return;
    }
    markers.forEach(function (marker, i) {
      $.get('/points/' + marker.modelName + '/' + marker.pointId)
        .done(function (data) {
          contents[i] = '<div class="mb-3">' + data + '</div>';
        })
        .fail(function (xhr, status, error) {
          console.error('Error loading marker data for ' + marker.modelName + '/' + marker.pointId + ':', error);
        })
        .always(function () {
          pending -= 1;
          if (pending === 0) {
            finish();
          }
        });
    });
  },

  setMapBounds: function (bounds, config) {
    if (config.boundingBox) {
      console.log('using config.boundingBox');
      this.fitValidBounds(config.boundingBox);
    } else if (config.polygonPaths && config.polygonPaths.length > 0) {
      console.log('using config.polygonPaths');
      window.map.fitBounds(bounds);
    } else if (config.points && config.points.length > 0) {
      console.log('using config.points');
      window.map.fitBounds(bounds);
    } else {
      console.log('using default view');
      this.setDefaultView();
    }
  },

  setupDynamicLoading: function (config) {
    var self = this;
    var isFirstLoad = true;
    google.maps.event.addListenerOnce(window.map, 'idle', function () {
      window.map.addListener('bounds_changed', function () {
        var bounds = window.map.getBounds().toJSON();

        // Normalize bounds when crossing the antimeridian (date line)
        // If west > east, we're crossing the date line
        var west = bounds['west'];
        var east = bounds['east'];

        if (west > east) {
          // When crossing date line, convert east from negative to 0-360 range
          east += 360;
        }

        var q = {
          south: bounds['south'],
          west: west,
          north: bounds['north'],
          east: east,
        };

        var url = config.url;
        var urlParts = url.split('?');
        var basePath = urlParts[0];
        var urlParams = {};

        if (urlParts.length > 1) {
          urlParams = $.deparam(urlParts[1]);
        }

        var queryParams = $.deparam(window.location.search.substring(1));

        // The map's width in pixels, so maps of many people can size their hexagons to the screen
        var requestParams = jQuery.extend({}, urlParams, queryParams, q, { display: 'map', width: Math.round($('#map-canvas').width()) });
        var jsonUrl = basePath + '.json?' + $.param(requestParams);

        clearTimeout(window.mapTimer);
        var timeout = self.dynamicLoadingTimeout;
        window.mapTimer = setTimeout(function () {

          $.ajax({
            url: jsonUrl,
            method: 'GET',
            dataType: 'json',
            success: function (data) {
              self.updateMapWithNewData(data, config, isFirstLoad);
              isFirstLoad = false;
            },
            error: function (xhr, status, error) {
              console.error('Failed to load map data:', error);
            }
          });
        }, timeout);
      });

      google.maps.event.trigger(window.map, 'bounds_changed');
    });
  },

  // Maps of many people (/map.json) come as cells, each a hexagon of a grid with how many people are in it: draw each,
  // darker the more people are in it, so it reads as an area, not a place, with the count on it once the hexagons are
  // big enough to hold one
  drawCells: function (cells, bounds) {
    (window.mapCells || []).forEach(function (shape) { shape.setMap ? shape.setMap(null) : (shape.map = null); });
    window.mapCells = [];
    if (!cells || cells.length === 0) return;

    var color = cssColor('var(--theme-500)');
    // Shade by where a count ranks among the map's different counts, not by its size, so the shades spread evenly over
    // the hexagons: a city's thousands don't wash out the dozens and hundreds around it, and each step up in count is a
    // step darker however big the step
    var counts = cells.map(function (cell) { return cell.count; })
      .filter(function (count, i, all) { return all.indexOf(count) === i; })
      .sort(function (a, b) { return a - b; });
    // Corners 0 and 3 are the hexagon's furthest apart east to west
    var width = Math.abs(cells[0].corners[0][1] - cells[0].corners[3][1]);
    var widthPixels = width * 256 * Math.pow(2, window.map.getZoom()) / 360;

    cells.forEach(function (cell) {
      var path = cell.corners.map(function (corner) { return { lat: corner[0], lng: corner[1] }; });
      var shade = counts.length > 1 ? counts.indexOf(cell.count) / (counts.length - 1) : 1;
      window.mapCells.push(new google.maps.Polygon({
        map: window.map,
        paths: path,
        clickable: false,
        strokeColor: color,
        strokeOpacity: 0.6,
        strokeWeight: 0.5,
        fillColor: color,
        fillOpacity: 0.1 + (0.55 * shade)
      }));
      path.forEach(function (corner) { bounds.extend(corner); });

      if (widthPixels >= 32) {
        var label = document.createElement('div');
        label.className = 'map-cell-count';
        label.textContent = cell.count;
        window.mapCells.push(new google.maps.marker.AdvancedMarkerElement({
          map: window.map,
          position: { lat: cell.lat, lng: cell.lng },
          content: label
        }));
      }
    });
  },

  updateMapWithNewData: function (data, config, isFirstLoad) {
    var bounds = new google.maps.LatLngBounds();
    var markers = [];
    this.clearAreas();
    if (data.points && data.points.length > 0) {
      markers = this.createMarkers(data.points, window.mapInfoWindow, bounds);
    }
    this.drawCells(data.cells, bounds);

    window.markerClusterer.clearMarkers(true);
    window.markerClusterer.addMarkers(markers);

    if (data.pointsCount > (config.pointsLimit || 1000)) {
      $('#points-warning').show();
    } else {
      $('#points-warning').hide();
    }

    // Fit map to new points only on first load and if no specific bounds are configured
    if (isFirstLoad && !bounds.isEmpty() && !config.boundingBox && (!config.polygonPaths || config.polygonPaths.length === 0)) {
      window.map.fitBounds(bounds);
    }
  }
};
